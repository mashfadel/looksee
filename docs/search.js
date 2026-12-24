// Plays a few searches the way the app does them: type, a light hops across the wall of images, the right ones appear.
const searches = [
  { words: "video call", found: ["call", "facetime"], file: "Screenshot 2026-11-03 at 16.02.11.png", date: "November 3 in Desktop" },
  { words: "red sneakers", found: ["sneakers"], file: "IMG_4471.png", date: "June 20 in Pictures" },
  { words: "wifi password", found: ["wifi", "chat"], file: "IMG_3920.png", date: "August 14 in Pictures" },
  { words: "cat on the sofa", found: ["cat"], file: "IMG_2086.png", date: "April 9 in Downloads" },
];
const total = "all 4,218 images";
const wall = ["sunset", "code", "pasta", "chart", "cat", "map", "calendar", "call", "music", "sneakers", "mountain", "wifi", "pass", "kitten", "chat"];

const byID = (id) => document.getElementById(id);
const [composer, typed, status, images, pause] = ["composer", "typed", "status", "images", "pause"].map(byID);
const still = matchMedia("(prefers-reduced-motion: reduce)").matches;
let isPaused = still;

function draw(names, isFound) {
  images.className = isFound ? "images found" : "images";
  images.innerHTML = names.map((name, i) => {
    const [ratio, inside] = drawings[name];
    const fit = isFound ? "xMidYMid meet" : "xMidYMid slice";
    return `<div class="tile${isFound && i === 0 ? " lit" : ""}" style="--r:${ratio};--i:${i}"><svg viewBox="0 0 ${ratio * 100} 100" preserveAspectRatio="${fit}" font-family="-apple-system, system-ui, sans-serif">${inside}</svg></div>`;
  }).join("");
}

function showFound({ words, found, file, date }) {
  typed.textContent = words;
  composer.classList.add("is-open", "has-found");
  status.textContent = `${found.length === 1 ? "1 match" : `${found.length} matches`}. Searched ${total}`;
  byID("name").textContent = file;
  byID("date").textContent = date;
  draw(found, true);
}

/** Waits, and keeps waiting while paused or while the page is in the background. */
async function wait(time) {
  await new Promise((done) => setTimeout(done, time));
  while (isPaused || document.hidden) await new Promise((done) => setTimeout(done, 150));
}

function hop() {
  const tiles = [...images.children].filter((tile) => tile.offsetTop < images.offsetTop + images.offsetHeight), lit = tiles.findIndex((tile) => tile.classList.contains("lit"));
  tiles[lit]?.classList.remove("lit");
  let next = lit;
  while (next === lit) next = Math.floor(Math.random() * tiles.length);
  tiles[next].classList.add("lit");
}

async function play() {
  for (let turn = 0; ; turn = (turn + 1) % searches.length) {
    const search = searches[turn];
    composer.classList.remove("is-open", "has-found");
    typed.textContent = "";
    await wait(900);
    status.textContent = `Searching ${total}`;
    draw(wall, false);
    composer.classList.add("is-open");
    for (const letter of search.words) {
      typed.textContent += letter;
      if (typed.textContent.length % 2) hop();
      await wait(85);
    }
    for (let i = 0; i < 4; i++) { hop(); await wait(170); }
    showFound(search);
    await wait(3400);
  }
}

pause.addEventListener("click", () => {
  isPaused = !isPaused;
  pause.textContent = isPaused ? "Play animation" : "Pause animation";
});

// A star count is only worth showing once there are some.
fetch("https://api.github.com/repos/mashfadel/looksee")
  .then((answer) => answer.json())
  .then(({ stargazers_count: stars }) => {
    if (!(stars >= 10)) return;
    const count = document.createElement("b");
    count.textContent = Intl.NumberFormat("en", { notation: "compact", maximumFractionDigits: 1 }).format(stars);
    byID("source").append(count);
  })
  .catch(() => {});

if (still) {
  showFound(searches[0]);
  pause.hidden = true;
} else {
  play();
}
