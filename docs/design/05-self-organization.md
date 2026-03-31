# 05 — Self-organization

## The core problem

A compiler that self-organizes can't ask questions it doesn't already know
how to ask. The seed binary must be capable enough to probe the environment
before it knows what the environment supports.

This means the seed must be written to the lowest common denominator of all
targets. The same logical program, compiled three ways from the same seed source.
That seed program's first job isn't compilation — it's interrogation.

## Three layers of self-organization

### Layer 1: Hardware interrogation

Asks: what CPU am I on, how much memory exists, what storage is available?

Each platform uses different mechanisms:
- **x86 real mode (V30)**: INT 12h for base memory, INT 15h for extended,
  PUSH SP trick for CPU type, INT 13h for disk presence
- **x86 protected (486)**: CPUID instruction, INT 15h E820 memory map,
  then enter protected mode
- **68k Mac**: Gestalt manager (gestaltProcessorType, gestaltPhysicalRAMSize,
  gestaltSystemVersion)

Output: the 16-byte capability record (see `02-capability-record.md`).

### Layer 2: Capability mapping

Reads the capability record and produces a feature gate table.

Each language feature has three states:
- **Locked**: hardware cannot support it (permanent)
- **Unlockable**: hardware can support it, but compiler hasn't grown that far
- **Active**: compiled and available for use

The V30 with 640KB may permanently lock closures. The Versa with 8MB marks
closures as unlockable once earlier stages are active. The capability record
is the only input — no human configuration required.

### Layer 3: Growth sequencing

Determines in what order to unlock features such that each new feature is
compiled by features that already exist.

**The topological constraint**: Nothing reaches forward. The seed compiles
Stage 1. Stage 1 compiles Stage 2 using only seed-level features. Stage 2
compiles Stage 3 using Stage 1 features. Each rung is solid before the next
is placed.

Critical implication: you can't use generics to implement the generic system.
You can't use closures to implement the closure compiler.

## The self-check

At each stage, the compiler compiles itself and checks that the output is
bit-identical to its own binary.

```
current binary
  → compiles its own source
    → produces output binary
      → compare byte-by-byte
        → if identical: stage trusted, proceed to next growth step
        → if different: something is wrong, HALT
```

This is not just a confidence check. It is the mechanism by which the system
proves it understands itself well enough to reproduce itself.

Every time a new branch grows, it passes this test before the tree trusts it.

## The bootstrapping chain

```
Stage 0: hand-written assembly seed (per platform, ~300 lines each)
  ↓ probes hardware
  ↓ writes capability record to 0x0800
  ↓ reads capability record
  ↓ loads Stage 1 binary
  
Stage 1: Tier 0 compiler (compiled from tier0/*.t0 by seed)
  ↓ self-check: compiles itself, verifies bit-identical output
  ↓ reads capability record
  ↓ if Tier 1 unlockable: compiles tier1/*.t0
  
Stage 2: Tier 1 compiler (if hardware supports it)
  ↓ self-check
  ↓ if Tier 2 unlockable: compiles tier2/*.t0
  
Stage 3: Tier 2 compiler (if hardware supports it)
  ↓ self-check
  ↓ if Tier 3 unlockable: compiles tier3/*.t0
```

## The trust problem

No matter how deep you go, you trust something.

The seed assembly (~300 lines per platform) is the bottom of the trust chain.
It is small enough that a human can read and verify it in an afternoon. That's
the whole point — the trust doesn't disappear, it bottoms out at something
auditable.

This is Ken Thompson's "Trusting Trust" problem made visible and deliberately
minimized. The Bootstrappable Builds project approaches this from a 357-byte
binary called hex0. We approach it from ~900 lines of assembly across three
platforms. The principle is the same.

## The capability manifest format

The capability record is designed to be read without any language features
beyond Tier 0:

```
// Reading the capability record in Tier 0
let base:  u16 = 0x0800;
let magic: u32 = load_u32(base);        // offset 0
let cpu:   u8  = load_u8(base + 4);     // offset 4
let flags: u8  = load_u8(base + 5);     // offset 5
let ram:   u16 = load_u16(base + 6);    // offset 6
let stor:  u8  = load_u8(base + 8);     // offset 8

// Tier 1 check: ram > 64KB and storage present
if ram > 64 {
    if stor != 0 {
        // proceed to compile tier1/
    }
}
```

Every operation there is in the 14-op floor. The self-organization logic
itself is expressible at Tier 0.

## The divergence question

What happens when two targets grow incompatible dialects?

The Versa unlocks generics in Tier 2. The V30 never does. Source code written
for the Versa using generics may not compile on the V30.

This is resolved by policy: **one language with a capability floor**.

Code that uses Tier 2 features will not compile on a Tier 0 machine. That's
not a bug — it's the contract. The programmer knows their target's capability
tier. The compiler reports which tier a feature requires.

There is no attempt to automatically degrade or emulate higher-tier features
on lower-tier hardware. The language is honest about what each machine can do.

Source code that must run on the V30 is written in Tier 0. Source code that
only needs to run on the Versa can use Tier 2. The capability tiers are a
portability contract, not a compatibility nightmare.
