"""Makes the files in App/Resources/Models from the published TinyCLIP weights.

Put config.json, tokenizer.json and model.safetensors from
https://huggingface.co/wkcn/TinyCLIP-ViT-40M-32-Text-19M-LAION400M in a folder, then in this one:

    pip install torch safetensors coremltools numpy
    python convert.py <weights folder> <output folder>
"""
import sys, numpy as np, torch, coremltools as ct, json, os
import coremltools.optimize.coreml as cto
from tiny import load, byte_map
W, OUT = sys.argv[1], sys.argv[2]
os.makedirs(OUT, exist_ok=True)
looker, reader, tok = load(W)
torch.set_grad_enabled(False)
fp = dict(convert_to='mlprogram', minimum_deployment_target=ct.target.macOS15, compute_precision=ct.precision.FLOAT16)
eight = cto.OptimizationConfig(global_config=cto.OpLinearQuantizerConfig(mode='linear_symmetric'))
x = torch.rand(1, 3, 224, 224)
m = ct.convert(torch.jit.trace(looker, x), inputs=[ct.ImageType(name='image', shape=x.shape, scale=1/255, color_layout=ct.colorlayout.RGB)],
               outputs=[ct.TensorType(name='look')], **fp)
m = cto.linear_quantize_weights(m, eight)
ids, end = tok('a red rose')
t = ct.convert(torch.jit.trace(reader, (ids.int(), end)), inputs=[ct.TensorType(name='tokens', shape=(1, 77), dtype=np.int32), ct.TensorType(name='end', shape=(1, 77), dtype=np.float32)],
               outputs=[ct.TensorType(name='look')], **fp)
t = cto.linear_quantize_weights(t, eight)
for k, s in ((m, 'Turns a picture into 512 numbers.'), (t, 'Turns words into 512 numbers.')):
    k.author, k.license, k.short_description = 'TinyCLIP by Microsoft Research, converted to Core ML', 'MIT', s
m.save(OUT + '/LookImage.mlpackage'); t.save(OUT + '/LookText.mlpackage')
open(OUT + '/LookWords.txt', 'w').write('\n'.join(' '.join(p) for p in tok.merges) + '\n')
# the vocabulary must follow from the merges, since that is all the app ships
bs = list(byte_map().values())
order = bs + [b + '</w>' for b in bs] + [a + b for a, b in tok.merges]
assert all(tok.vocab[p] == i for i, p in enumerate(order)), 'vocabulary order'
for source, target in (('concepts.txt', 'LookConcepts.bin'), ('names.txt', 'LookNames.bin')):
    rows = torch.cat([reader(*tok(l.strip())) for l in open(source) if l.strip()])
    rows.numpy().astype('float32').tofile(f'{OUT}/{target}')
# check the converted text model against the original
for q in ('a red rose', 'video call'):
    i, e = tok(q)
    y = t.predict({'tokens': i.numpy().astype('int32'), 'end': e.numpy()})['look'][0]
    print(q, i[0, :6].tolist(), 'agreement', round(float(y @ reader(i, e)[0].numpy() / np.linalg.norm(y)), 4))
