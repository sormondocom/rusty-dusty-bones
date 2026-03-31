# 03 — Growth tiers

## The tree principle

The seed compiles itself on every target. Each target's capabilities determine
which language features can be unlocked next. No target is a dead end — each
grows as far as its hardware allows.

The language isn't fixed at design time. It's the union of what every target
can support, and the seed is the intersection.

## Tier 0 — seed (1960s floor)

**Capability gate**: None. Runs on any stored-program machine since ~1960.

**Compiles on**: V30, 486, 68k, anything with the 14 ops.

**Language features**:
- `fn` — functions with fixed signatures, no closures
- `let` / `let mut` — local bindings, explicitly typed (no inference)
- `if` / `else` — compiles to CMP + conditional branch
- `loop` / `break` — only one loop form; while/for are Tier 1 sugar
- `struct` — named fields, fixed layout, no generics, max 16 fields
- `enum` — tagged union, unit variants and single-field tuple variants
- `match` — integer literals, bool, enum variant, wildcard only
- `*const T` / `*mut T` — raw pointers, LOAD/STORE only
- `const` — compile-time integer literals only
- `extern { }` — declare external symbols (BIOS calls, OS entry points)
- Primitive types: `u8 u16 u32 i8 i16 i32 bool ()`
- `as` — explicit numeric cast only
- Array types `[T; N]` — fixed-size, stack-allocated, literal size only
- `return` — explicit return statement
- `offset_of(Type, field)` — compile-time field offset (built-in)
- Compound assignment: `+= -= |= &= ^= <<= >>=`

**Not available at Tier 0**:
- Type inference
- Method calls (`x.foo()`) — only free functions
- Traits or impl blocks
- Generics of any kind
- String literals (no heap)
- Float types
- Closures
- `while` or `for` loops
- Chained field access (`a.b.c`)
- Operator precedence (use parentheses)

**IR operations used**: The full 14-op floor, nothing more.

**Parser complexity**: Single forward pass, one token lookahead, no backtracking.

## Tier 1 — basic extension

**Capability gate**:
- `ram_kb > 64`
- `storage_flags != 0` (any storage present)

**Newly available**:
- `impl` blocks — methods on structs and enums
- `trait` — static dispatch only (no vtables yet)
- Arrays in more contexts — iteration, passing by pointer
- `for` loop over ranges — sugar over `loop` + counter
- `while` loop — sugar over `loop` + `if` + `break`
- `u64` / `i64` — may be emulated on 16-bit targets
- Hardware `MUL` if present, or shift-add synthesis if not
- Chained field access `a.b.c` (now type checker has enough structure)

**New IR ops**: `MUL` (or synthesized), `LOAD_OFFSET`, `STORE_OFFSET`

**Notes**: The V30/UltraLite may reach Tier 1 if the RAM drive has sufficient
space for intermediate files. The floppy alone is tight.

## Tier 2 — mid growth

**Capability gate**:
- `cpu_flags & 0x01` (32-bit flat addressing)
- `storage_flags & 0x02` (HDD present — generics produce large binaries)
- `ram_kb > 1024`

**Newly available**:
- `trait` objects — dynamic dispatch via vtable pointer
- Generics (monomorphized) — one copy per concrete type
- Slices `&[T]` — pointer + length pair (requires flat addressing)
- Non-capturing closures — function pointer only, no environment
- `Result<T, E>` — now expressible as enum with two type-parameterized variants
- `Option<T>` — nullable pointer pattern
- `impl Trait` for static dispatch in function signatures

**New IR ops**: `CALL_INDIRECT` (vtable), `LOAD_INDIRECT`, `ALLOCA`

**Notes**: The Versa 486 is the natural home for Tier 2. Flat 32-bit addressing
unlocks slices and vtables. The HDD means intermediate files for large
monomorphized binaries are practical.

## Tier 3 — full growth

**Capability gate**:
- `ram_kb > 4096`
- `storage_kb > 10000`
- `cpu_flags & 0x01` (32-bit required)

**Newly available**:
- Capturing closures — heap-allocated environment struct
- Full lifetime checker (borrow analysis pass — large, slow)
- `String` / `Vec<T>` — heap-allocated (requires allocator)
- Full generics with complex monomorphization
- `async` / `await` — state machine transform (very complex)
- Macro system (requires full parser + hygiene analysis)

**New IR ops**: `HEAP_ALLOC`, `HEAP_FREE`, `CALL_CLOSURE`

**Notes**: Mac OS 8 with 32MB+ is the natural Tier 3 target. The cooperative
multitasking model actually simplifies the async story — there's no preemption
to worry about.

## The growth topology

Each tier is compiled by the tier before it. This is the topological ordering
constraint:

- Tier 0 compiles Tier 0 source (self-hosting check)
- Tier 0 compiler compiles Tier 1 source (using only Tier 0 features in
  the compiler itself)
- Tier 1 compiler compiles Tier 2 source
- Tier 2 compiler compiles Tier 3 source

Nothing reaches forward. No Tier N feature is used to implement itself.

## The self-check

At each stage, the compiler compiles itself and checks that the output is
bit-identical to its own binary. If it matches, the stage is trusted and the
next growth step begins. If it doesn't, something is wrong — halt.

This is the reproducible builds principle applied recursively. Trust is not
assumed; it is verified at every rung of the ladder.

## Platform capability summary

| Machine | Tier 0 | Tier 1 | Tier 2 | Tier 3 |
|---|---|---|---|---|
| NEC UltraLite (V30, 640KB, RAM drive) | Always | If RAM drive has space | No (16-bit) | No |
| NEC Versa (486SL, 8MB, HDD) | Always | Always | Yes | Marginal |
| Mac OS 8 (68k, 32MB, HDD) | Always | Always | Yes | Yes |
| Mac OS 8 (PPC, 128MB, HDD) | Always | Always | Yes | Yes |
