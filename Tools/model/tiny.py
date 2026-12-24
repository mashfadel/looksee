"""TinyCLIP (ViT-40M/32 image, 19M text) in plain PyTorch, loading the published weights."""
import json, re, sys, functools
import torch, torch.nn as nn, torch.nn.functional as F
from safetensors.torch import load_file


class Layer(nn.Module):
    def __init__(self, width, hidden, heads):
        super().__init__()
        self.heads = heads
        self.q, self.k, self.v, self.o = (nn.Linear(width, width) for _ in range(4))
        self.n1, self.n2 = nn.LayerNorm(width), nn.LayerNorm(width)
        self.f1, self.f2 = nn.Linear(width, hidden), nn.Linear(hidden, width)

    def forward(self, x, mask=None):
        b, n, w = (int(v) for v in x.shape)
        y = self.n1(x)
        q, k, v = (m(y).view(b, n, self.heads, w // self.heads).transpose(1, 2) for m in (self.q, self.k, self.v))
        a = (q @ k.transpose(-1, -2)) * (w // self.heads) ** -0.5
        if mask is not None: a = a + mask
        y = (a.softmax(-1) @ v).transpose(1, 2).reshape(b, n, w)
        x = x + self.o(y)
        return x + self.f2(F.gelu(self.f1(self.n2(x))))


def layers(s, prefix, c):
    out = nn.ModuleList()
    for i in range(c['num_hidden_layers']):
        l, p = Layer(c['hidden_size'], c['intermediate_size'], c['num_attention_heads']), f'{prefix}.encoder.layers.{i}.'
        for ours, theirs in dict(q='self_attn.q_proj', k='self_attn.k_proj', v='self_attn.v_proj', o='self_attn.out_proj',
                                 n1='layer_norm1', n2='layer_norm2', f1='mlp.fc1', f2='mlp.fc2').items():
            m = getattr(l, ours)
            m.weight.data, m.bias.data = s[p + theirs + '.weight'], s[p + theirs + '.bias']
        out.append(l)
    return out


def norm(s, name):
    m = nn.LayerNorm(s[name + '.weight'].shape[0])
    m.weight.data, m.bias.data = s[name + '.weight'], s[name + '.bias']
    return m


class Looker(nn.Module):
    def __init__(self, s, c):
        super().__init__()
        p = 'vision_model'
        w = s[p + '.embeddings.patch_embedding.weight']
        self.patch = nn.Conv2d(3, w.shape[0], c['patch_size'], c['patch_size'], bias=False)
        self.patch.weight.data = w
        self.cls = nn.Parameter(s[p + '.embeddings.class_embedding'].view(1, 1, -1))
        self.pos = nn.Parameter(s[p + '.embeddings.position_embedding.weight'][None])
        self.pre, self.post = norm(s, p + '.pre_layrnorm'), norm(s, p + '.post_layernorm')
        self.layers = layers(s, p, c)
        self.proj = nn.Parameter(s['visual_projection.weight'].t())
        self.register_buffer('mean', torch.tensor([0.48145466, 0.4578275, 0.40821073]).view(1, 3, 1, 1))
        self.register_buffer('std', torch.tensor([0.26862954, 0.26130258, 0.27577711]).view(1, 3, 1, 1))

    def forward(self, image):  # 0...1
        x = self.patch((image - self.mean) / self.std).flatten(2).transpose(1, 2)
        x = self.pre(torch.cat([self.cls, x], 1) + self.pos)
        for l in self.layers: x = l(x)
        y = self.post(x[:, 0]) @ self.proj
        return y / y.pow(2).sum(-1, keepdim=True).sqrt()


class Reader(nn.Module):
    def __init__(self, s, c):
        super().__init__()
        p = 'text_model'
        self.token = nn.Embedding.from_pretrained(s[p + '.embeddings.token_embedding.weight'])
        self.pos = nn.Parameter(s[p + '.embeddings.position_embedding.weight'][None])
        self.layers = layers(s, p, c)
        self.post = norm(s, p + '.final_layer_norm')
        self.proj = nn.Parameter(s['text_projection.weight'].t())
        self.register_buffer('mask', torch.full((77, 77), -1e4).triu(1)[None, None])

    def forward(self, tokens, end):  # end: one-hot position of the last token
        x = self.token(tokens) + self.pos
        for l in self.layers: x = l(x, self.mask)
        y = (self.post(x) * end[..., None]).sum(1) @ self.proj
        return y / y.pow(2).sum(-1, keepdim=True).sqrt()


@functools.lru_cache()
def byte_map():
    bs = list(range(33, 127)) + list(range(161, 173)) + list(range(174, 256))
    cs, n = bs[:], 0
    for b in range(256):
        if b not in bs: bs.append(b); cs.append(256 + n); n += 1
    return dict(zip(bs, map(chr, cs)))


class Tokenizer:
    def __init__(self, path):
        m = json.load(open(path))['model']
        self.vocab = m['vocab']
        self.merges = [tuple(x.split(' ')) if isinstance(x, str) else tuple(x) for x in m['merges']]
        self.rank = {p: i for i, p in enumerate(self.merges)}

    def word(self, w):
        parts = [byte_map()[b] for b in w.encode()]
        parts[-1] += '</w>'
        while len(parts) > 1:
            best = min(range(len(parts) - 1), key=lambda i: self.rank.get((parts[i], parts[i + 1]), 1e9))
            if (parts[best], parts[best + 1]) not in self.rank: break
            parts[best:best + 2] = [parts[best] + parts[best + 1]]
        return [self.vocab[p] for p in parts]

    def __call__(self, text):
        ids = [i for w in re.findall(r"'s|'t|'re|'ve|'m|'ll|'d|[^\W\d_]+|\d|[^\s\w]+|_+", text.lower()) for i in self.word(w)][:75]
        ids = [49406] + ids + [49407]
        end = torch.zeros(1, 77); end[0, len(ids) - 1] = 1
        return torch.tensor([ids + [49407] * (77 - len(ids))]), end


def load(folder):
    c, s = json.load(open(folder + '/config.json')), load_file(folder + '/model.safetensors')
    return Looker(s, c['vision_config']).eval(), Reader(s, c['text_config']).eval(), Tokenizer(folder + '/tokenizer.json')
