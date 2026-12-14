# README animation source

motion.html is the standalone Material Design webpage for previewing the nine looping animations. It renders the Quest Touch Plus controller model and the spatial-screen examples into a 4:3 canvas. motion.js contains the animation and controller geometry. quest_features.html uses the same screen for floating windows and danmaku. Open it locally to preview the danmaku loop.

To export the GIFs referenced by the project README, install Node.js, Microsoft Edge, and this directory's dependencies. Run `npm install`, then `npm run gifs`. The renderer serves the local model and texture over HTTP, captures 32 frames from each animation, and writes the GIFs under `assets/readme/`.

Run `node render-danmaku.cjs` to capture the floating-danmaku webpage frame by frame and export `../../assets/readme/11_floating_danmaku.gif`.

The controller mesh and local Three.js library retain their separate licenses. See [third-party notices](THIRD_PARTY_NOTICES.md).
