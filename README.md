# Orchard Idle

An idle clicker style game built in Odin and compiled to WebAssembly.

## What is this

You run a fruit farm and expand your operations over time. It is intentionally simple, built mainly to explore Odin, WebAssembly, and driving the HTML DOM directly from the Wasm side without a framework or the official Odin JS runtime.

If you are learning Odin too, you might also find [Odin Tutorials](https://github.com/ewaldhorn/odin_tutorials) useful.

### Features

Not many, I didn't want to overcomplicate things.

There are two ways to harvest, and you start of with just manual harvesting being available. As soon as you've bought your first plot, you automatically harvest fruit as well. Apart from plots, you also have the option of buying some upgrades with fruit that make your farm a bit more productive.

Once you've harvested more than 100k fruit in the season, you have the option to prestige. This adds a productivity bonus and these stack up, so you can prestige a couple of times to get really good at growing fruit.

Saving should be automatic every 5 seconds, to local storage. So it's tied to the browser you are playing on, there are no game servers involved. Loading happens automatically as well, and, if you've been gone for a while, it tries to catch up, up to 24 hours at a time.

There's a number scale that tries to keep numbers simple to read, but, at some stage, you outgrow the scale and then it's scientific notation all the way. When that happens, know you've wasted way too much time on this game!

## Requirements

* [Odin](https://odin-lang.org/) with the `js_wasm32` target available.
* A local HTTP server to serve the built files (browsers block loading WebAssembly directly from `file://`). `run.sh` uses `http-server` if installed, or falls back to `python3`.

## Building and Running

Build the WebAssembly binary and stage the web assets into `docs/`:

```sh
./build.sh
```

Build and serve locally on `http://localhost:9900`:

```sh
./run.sh
```

If you deploy `docs/` as static files (for example via GitHub Pages), make sure the server sends the `application/wasm` MIME type for best loading performance. `web/bridge.js` prefers streaming compilation and falls back to `arrayBuffer` instantiation if needed.

## Testing

Run the simulation unit tests natively without needing a browser:

```sh
./test.sh
```

This runs `odin test src/sim -vet` with Odin's memory tracker enabled. Each `*_test.odin` file starts with `#+build !js` so the test files (which import `core:testing` and transitively `core:os`) are excluded from the `js_wasm32` build. If you forget to add that, the build will fail, because some of the libraries used during testing, like `core:os` aren't available for the `js_wasm32` target.

## How the Bridge Works

Instead of using Odin's bundled JavaScript runtime, `web/bridge.js` implements a minimal `odin_env` (math, time, console output, trap/abort, `rand_bytes`) and a small `dom_env` matching `src/dom/dom.odin`. Live JS objects are stored in a table indexed by `dom.Handle` (with `0` reserved for `INVALID` and a free list for recycling handles). DOM events dispatch back into Odin through a single exported callback (`app_invoke_callback(id: u32)`).

You totally could use Odin's really good JavaScript runtime, I just wanted to do a deep dive for myself out of curiousity more than anything else.

Rendering is capped at about 20 FPS, list rows update at most every 100 ms, and UI text and attributes are cached so unchanged frames skip redundant DOM writes. In theory anyway, I tried my best to optimise it.

## License

See [LICENSE](LICENSE).
