# 04 — Tier 0 grammar

## Design constraints

The grammar must be parseable by a program written in itself. That means:

- No dynamic memory (no growing token streams, no heap-allocated AST nodes)
- Single forward pass with one token of lookahead
- No backtracking
- No operator precedence (use parentheses instead)
- No type inference (every binding explicitly typed)
- Parser works in bounded memory — fixed-size arrays only

## Notation

EBNF-style. `?` = optional, `*` = zero or more, `+` = one or more,
`|` = alternative, `( )` = grouping, `'x'` = literal character.

Keywords in **bold**. Token classes in ALLCAPS.

## Grammar

### Top level

```
program     = item*
item        = fn_def | struct_def | enum_def | const_def | extern_def
```

### Declarations

```
fn_def      = 'fn' IDENT '(' param_list ')' return_type? block
param_list  = ( param ( ',' param )* )?
param       = IDENT ':' type_expr
return_type = '->' type_expr
```

Max 8 parameters enforced at parse time — fits in registers + fixed stack frame.

```
struct_def  = 'struct' IDENT '{' field_list '}'
field_list  = ( IDENT ':' type_expr ',' )* ( IDENT ':' type_expr )?
```

Trailing comma allowed. Max 16 fields per struct.

```
enum_def    = 'enum' IDENT '{' variant_list '}'
variant_list = ( IDENT ( '(' type_expr ')' )? ',' )*
```

Variants are unit (no payload) or single-field tuple only.
No struct variants at Tier 0.

```
const_def   = 'const' IDENT ':' type_expr '=' literal ';'
```

Const must be a literal — no const expressions. Compiler substitutes at use site.

```
extern_def  = 'extern' '{' extern_fn* '}'
extern_fn   = 'fn' IDENT '(' param_list ')' return_type? ';'
```

Body-less function declarations. Used for BIOS calls, OS entry points.

### Types

```
type_expr   = prim_type | ptr_type | array_type | IDENT

prim_type   = 'u8' | 'u16' | 'u32' | 'i8' | 'i16' | 'i32' | 'bool' | '()'

ptr_type    = '*' 'const' type_expr | '*' 'mut' type_expr

array_type  = '[' type_expr ';' INT_LIT ']'
```

No u64/i64 at Tier 0 — emulation across 16/32-bit targets is inconsistent.
Array sizes must be integer literals — no const generics.

### Statements

```
block       = '{' stmt* expr? '}'
```

Final expression without semicolon is the block's value. Unit `()` if omitted.

```
stmt        = let_stmt | let_mut_stmt | assign_stmt | expr_stmt | return_stmt

let_stmt    = 'let' IDENT ':' type_expr '=' expr ';'
let_mut_stmt = 'let' 'mut' IDENT ':' type_expr '=' expr ';'
```

Type annotation required — no inference at Tier 0.

```
assign_stmt = place_expr assign_op expr ';'

assign_op   = '=' | '+=' | '-=' | '|=' | '&=' | '^=' | '<<=' | '>>='

place_expr  = IDENT
            | '*' expr
            | IDENT '.' IDENT
            | IDENT '[' expr ']'
```

Places: local variable, pointer deref, struct field, array index.
Chaining (`a.b.c`) not allowed at Tier 0 — simplifies type checking.

```
return_stmt = 'return' expr? ';'
expr_stmt   = expr ';'
```

### Expressions

```
expr        = if_expr | loop_expr | match_expr | break_expr | binop_expr

binop_expr  = unop_expr ( binop unop_expr )*
```

Left-associative, flat — no precedence. Use parentheses.

```
binop       = '+' | '-' | '*' | '/' | '%'
            | '&' | '|' | '^' | '<<' | '>>'
            | '==' | '!=' | '<' | '>' | '<=' | '>='
            | '&&' | '||'

unop_expr   = ( '!' | '-' | '*' | '&' | '&mut' ) unop_expr | primary

primary     = literal
            | IDENT
            | call_expr
            | field_expr
            | index_expr
            | cast_expr
            | struct_expr
            | offset_of_expr
            | '(' expr ')'

call_expr   = IDENT '(' arg_list ')'
arg_list    = ( expr ( ',' expr )* )?
```

Direct calls only. No method calls. No function pointers at Tier 0.
IDENT must resolve to fn_def or extern_fn.

```
field_expr  = IDENT '.' IDENT
index_expr  = IDENT '[' expr ']'
cast_expr   = primary 'as' prim_type
struct_expr = IDENT '{' IDENT ':' expr ( ',' IDENT ':' expr )* '}'
```

Struct literals: all fields explicit. No shorthand. No update syntax `..`.

```
offset_of_expr = 'offset_of' '(' IDENT ',' IDENT ')'
```

Built-in that resolves at compile time to the byte offset of a struct field.
Returns a `u16`. Essential for writing struct data to memory by hand.

### Control flow

```
if_expr     = 'if' expr block ( 'else' ( block | if_expr ) )?

loop_expr   = 'loop' block

break_expr  = 'break' expr?
```

Only `loop` at Tier 0. No `while`, no `for` — both are sugar added at Tier 1.

```
match_expr  = 'match' expr '{' match_arm+ '}'
match_arm   = match_pat '=>' ( expr | block ) ','

match_pat   = INT_LIT
            | BOOL_LIT
            | IDENT               -- enum variant (unit)
            | IDENT '(' IDENT ')' -- enum variant with binding
            | '_'                 -- wildcard
```

No nested patterns. No range patterns. No guards. No OR patterns (`|`).

### Literals and tokens

```
literal     = INT_LIT | BOOL_LIT | BYTE_LIT

INT_LIT     = [0-9]+              -- decimal
            | '0x' [0-9a-fA-F]+  -- hexadecimal
            | '0b' [01]+          -- binary

BOOL_LIT    = 'true' | 'false'

BYTE_LIT    = "b'" . "'"          -- single ASCII byte, gives u8

IDENT       = [a-zA-Z_][a-zA-Z0-9_]*
```

No string literals. No float literals. Hex and binary literals are essential
for hardware work — `0xFF`, `0b00000001` appear constantly in probe code.

### Keywords (16 total)

```
fn struct enum const extern
let mut
if else loop break match return
as true false
```

Plus the type keywords: `u8 u16 u32 i8 i16 i32 bool`

22 keywords total including type names. Fits in a fixed-size table with
linear search — no hash map needed.

## Parser notes

### Why no operator precedence?

A precedence-climbing or Pratt parser is elegant but requires a table or
recursive structure that costs code size and complexity. At Tier 0 we want
the parser to be as small and auditable as possible. Explicit parentheses
cost the programmer a little; they save the parser a lot.

### Why required type annotations?

The type checker is a single forward pass — it never revisits a binding to
resolve what it is. Type inference would require either constraint propagation
(expensive in memory) or multiple passes (expensive in time). Neither is
necessary for the seed.

### Why only `loop`?

`while cond { body }` desugars to `loop { if !cond { break; } body }`.
`for x in range { body }` desugars to a counter loop. Both desugarings
require either a transformation pass or a more complex AST node type.
At Tier 0 neither exists yet.

### The `_` identifier

`_` alone is a wildcard pattern in `match`. `_foo` is a normal identifier.
The lexer gives lone `_` the special token `TOK_UNDERSCORE`; the parser
handles it specially in pattern position.

## Extensions identified during use

Two small additions identified while writing example code:

1. `offset_of(Type, field)` — compile-time field byte offset.
   Without it, writing struct fields to memory requires manual offset
   arithmetic that breaks silently when fields are added.

2. Compound assignment operators (`+=`, `|=`, etc.) —
   `result |= FLAG_FLOPPY` is much cleaner than `result = result | FLAG_FLOPPY`.
   Desugars trivially; costs nothing to implement.

Both are in the grammar above.
