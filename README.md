# Orchard Idle

An idle clicker style game built in Odin.

## What is this

You run a fruit farm and you need to expand your operations. It's really simple, and mostly built
to learn more about Odin, Web Assembly and how to integrate with the HTML DOM from the Wasm side.

## Building

You just need Odin! That's it! Oh, and a way to server HTTP files, since even offline wasm can't
just be loaded from disk. But apart from that, nothing else. Tweak as you like, I tried to keep my
code documented and sane, but, results may vary.

## Testing

The `test.sh` script runs the simulation code. It's structured so that it runs without needing a 
browser, which turned out to be pretty handy.
