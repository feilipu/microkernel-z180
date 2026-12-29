# Host-test notes

- `tests/models/storage-system.lua` is at Lua's 200-local chunk limit. An
  instrumented copy must add zero new chunk-level `local`s; otherwise the Lua
  model fails to load and ticks misleadingly falls back to the `memory/` path.
  Instrument through existing function locals or a global (for example a
  `RELOAD_PC` global), not new top-level locals.
- The Lua model callbacks expose logical address, byte value, and cycle count,
  but not the current PC. Entry/exit tracing of routines such as `fn_open` and
  `fn_read` therefore needs a manual card/state dump or map inspection. A
  `pc_hook(pc, cycles)` callback or a `ticks.pc()` accessor in the existing
  callbacks is the known tooling improvement.
