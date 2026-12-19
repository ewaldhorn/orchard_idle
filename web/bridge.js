// Odin WebAssembly runtime and DOM handle table bridge.
//
// I deliberately do not use the Odin supplied JavaScript bridge, because, yes, I'm stubborn, but
// also because I really wanted to dig into how things work under the hood. I humbly suggest you
// use the official Odin bridge in your projects, this madness is just that, madness.
//
// In Odin, there's a dom.Handle that is used to map to jsValues here. I reserve slot 0 as null,
// and use freeList to keep track of which indexes can be recycled.
//
// The odin_env object provides Odin's needed Wasm environment requirements, while dom_env provides
// the bridge functionality. Mostly it's just a simple way for Odin to call into JavaScript. I did
// have to go through quite a debug phase to figure out what Odin required at minimum to boot up
// in this scenario, but I'm pretty happy with how small the actual JS surface ended up being.
//
// There's a ton of functionality that isn't here, of course, but it's also stuff I don't use, so
// I'm happy with it. And now I know how to add bridging capability if and when needed. This is
// a lot more maintenance overhead than just going the official Odin way, but also more fun.

(() => {
  "use strict";

  // UTF8 codecs shared across string reads and writes into WASM memory.
  // Since they get used a lot, they make sense as globals.
  const decoder = new TextDecoder("utf-8");
  const encoder = new TextEncoder("utf-8");

  globalThis.DomBridge = {
    // Fetches, instantiates, and starts a compiled Odin WebAssembly module.
    instantiate: async function (wasmUrl) {
      // Per instance handle table: index 0 is null (dom.INVALID), and released indices return to
      // freeList so long sessions can recycle them.
      const jsValues = [null];
      let nextHandle = 1;
      const freeList = [];

      // ------------------------------------------------------------------------------------------
      // Obtains a new handle for a jsValue, taking care to first see if there's a recycleable
      // index in freeList before creating a totally new handle.
      function getHandle(value) {
        if (value === undefined || value === null) return 0;
        const id = freeList.length > 0 ? freeList.pop() : nextHandle++;
        jsValues[id] = value;
        return id;
      }

      // ------------------------------------------------------------------------------------------
      // Clears a handle and puts the handle id into freeList so it can be recycled.
      function releaseHandle(id) {
        if (id <= 0 || id >= nextHandle || jsValues[id] === null) return;
        jsValues[id] = null;
        freeList.push(id);
      }

      // ------------------------------------------------------------------------------------------
      // Tracks registered event listeners per DOM node by "event:cbId" so duplicate registrations
      // replace rather than append.
      const listenerRegistry = new WeakMap();

      // ------------------------------------------------------------------------------------------
      // Active requestAnimationFrame IDs keyed by Odin callback ID. There can be multiple and this
      // just makes it a lot easier to manage them all in one place.
      const animationLoops = new Map();

      let wasmMemory;  // we'll get this from loading the wasm binary
      let wasmExports; // also loaded with the wasm binary

      // ------------------------------------------------------------------------------------------
      // Decodes an Odin UTF8 string slice (ptr, len) from WASM linear memory.
      function getStr(ptr, len) {
        return decoder.decode(new Uint8Array(wasmMemory.buffer, ptr, len));
      }

      // ------------------------------------------------------------------------------------------
      // Encodes a JS string into caller allocated WASM linear memory, clamping at maxLen.
      function putStr(ptr, str, maxLen) {
        const encoded = encoder.encode(str);
        const len = maxLen !== undefined ? Math.min(encoded.length, maxLen) : encoded.length;
        new Uint8Array(wasmMemory.buffer, ptr, len).set(encoded.subarray(0, len));
        return len;
      }

      // ------------------------------------------------------------------------------------------
      // The object needed to create the environment to load an Odin wasm binary.
      const importObject = {
        // Runtime intrinsics expected by Odin's js_wasm32 target.
        // Took some experimenting to get right, I think this is the bare minimum required,
        // but there are many, many more things you could load. I just didn't need them it seems.
        odin_env: {
          write: (fd, ptr, len) => {
            const str = getStr(ptr, len);
            if (fd === 1) { console.log(str); return; }
            if (fd === 2) { console.error(str); return; }
          },
          trap: () => { throw new Error("odin: trap"); },
          abort: () => { throw new Error("odin: abort"); },
          alert: (ptr, len) => { alert(getStr(ptr, len)); },
          open: (urlPtr, urlLen, namePtr, nameLen, specsPtr, specsLen) => {
            window.open(getStr(urlPtr, urlLen), getStr(namePtr, nameLen), getStr(specsPtr, specsLen));
          },
          time_now: () => BigInt(Date.now()),
          tick_now: () => performance.now(),
          time_sleep: () => {},
          sqrt: Math.sqrt,
          sin: Math.sin,
          cos: Math.cos,
          pow: Math.pow,
          fmuladd: (x, y, z) => x * y + z,
          ln: Math.log,
          exp: Math.exp,
          ldexp: (x, exp) => x * Math.pow(2, exp),
          rand_bytes: (ptr, len) => {
            crypto.getRandomValues(new Uint8Array(wasmMemory.buffer, ptr, len));
          },
        },

        // DOM ABI matching src/dom/dom.odin, providing the bridge between the game's Odin and
        // JavaScript to create and control elements.
        dom_env: {
          dom_get_global: (ptr, len) => getHandle(globalThis[getStr(ptr, len)]),
          dom_release_handle: (h) => releaseHandle(h),
          dom_now: () => performance.now(),

          dom_create_element: (tagPtr, tagLen) => getHandle(document.createElement(getStr(tagPtr, tagLen))),
          dom_append_child: (parent, child) => {
            const p = jsValues[parent];
            const c = jsValues[child];
            if (p && c) p.appendChild(c);
          },
          dom_get_element_by_id: (ptr, len) => {
            const el = document.getElementById(getStr(ptr, len));
            return el ? getHandle(el) : 0;
          },
          dom_set_property_str: (elem, keyPtr, keyLen, valPtr, valLen) => {
            const el = jsValues[elem];
            if (el) el[getStr(keyPtr, keyLen)] = getStr(valPtr, valLen);
          },
          dom_get_property_str: (elem, keyPtr, keyLen, outPtr, outLen) => {
            const el = jsValues[elem];
            if (!el) return 0;
            const val = String(el[getStr(keyPtr, keyLen)]);
            return putStr(outPtr, val, outLen);
          },
          dom_set_property_bool: (elem, keyPtr, keyLen, value) => {
            const el = jsValues[elem];
            if (el) el[getStr(keyPtr, keyLen)] = Boolean(value);
          },
          dom_class_list_add: (elem, ptr, len) => {
            const el = jsValues[elem];
            if (el) el.classList.add(getStr(ptr, len));
          },
          dom_class_list_remove: (elem, ptr, len) => {
            const el = jsValues[elem];
            if (el) el.classList.remove(getStr(ptr, len));
          },
          dom_set_style: (elem, kPtr, kLen, vPtr, vLen) => {
            const el = jsValues[elem];
            if (el) el.style[getStr(kPtr, kLen)] = getStr(vPtr, vLen);
          },

          dom_add_event_listener: (elem, eventPtr, eventLen, cbId) => {
            const el = jsValues[elem];
            if (!el) return;
            const event = getStr(eventPtr, eventLen);
            const fn = () => {
              wasmExports.app_invoke_callback(cbId);
            };
            let byKey = listenerRegistry.get(el);
            if (!byKey) {
              byKey = new Map();
              listenerRegistry.set(el, byKey);
            }
            const key = event + ":" + cbId;
            const prev = byKey.get(key);
            if (prev) el.removeEventListener(event, prev);
            byKey.set(key, fn);
            el.addEventListener(event, fn);
          },
          dom_start_animation_loop: (cbId) => {
            if (animationLoops.has(cbId)) return;
            const tick = () => {
              if (!animationLoops.has(cbId)) return;
              wasmExports.app_invoke_callback(cbId);
              if (!animationLoops.has(cbId)) return;
              animationLoops.set(cbId, requestAnimationFrame(tick));
            };
            animationLoops.set(cbId, requestAnimationFrame(tick));
          },
          dom_stop_animation_loop: (cbId) => {
            const rafId = animationLoops.get(cbId);
            if (rafId !== undefined) cancelAnimationFrame(rafId);
            animationLoops.delete(cbId);
          },

          dom_local_storage_get_item: (keyPtr, keyLen, outPtr, outLen) => {
            try {
              const val = localStorage.getItem(getStr(keyPtr, keyLen));
              if (val === null) return -1;
              return putStr(outPtr, val, outLen);
            } catch (_) {
              return -1;
            }
          },
          dom_local_storage_set_item: (keyPtr, keyLen, valPtr, valLen) => {
            try {
              localStorage.setItem(getStr(keyPtr, keyLen), getStr(valPtr, valLen));
            } catch (_) {}
          },
        },
      };

      // actually fetch the wasm binary
      const res = await fetch(wasmUrl);
      if (!res.ok) {
        throw new Error("HTTP " + res.status + " fetching " + wasmUrl);
      }

      // Prefer streaming compilation when the server sets application/wasm; fall back to
      // arrayBuffer instantiation on cloned response if not. Pretty standard for most wasm apps
      // I've worked on in the past couple of years.
      let wasm;
      if (typeof WebAssembly.instantiateStreaming === "function") {
        try {
          wasm = await WebAssembly.instantiateStreaming(res.clone(), importObject);
        } catch (_) {
          const bytes = await res.arrayBuffer();
          wasm = await WebAssembly.instantiate(bytes, importObject);
        }
      } else {
        const bytes = await res.arrayBuffer();
        wasm = await WebAssembly.instantiate(bytes, importObject);
      }

      wasmExports = wasm.instance.exports;
      wasmMemory = wasmExports.memory;
      wasmExports.app_main();
      return wasmExports;
    },
  };
})();
