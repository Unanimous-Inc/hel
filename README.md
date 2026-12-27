# hel

hel is a confined sandbox for JavaScript. It is a runtime you embed when a program has to run with
no ambient capability — no host files, no network, no process, no clock — and everything it can reach
is something the embedder handed it on purpose. Programs compile to bytecode and run on a VM whose
only way out is a host function the embedder registered; a run can be suspended at such a call,
saved as bytes, and finished later in another process.

It is meant for untrusted or model-written scripts that ask schema-described tools for data: the
embedder decides which tools exist and what each one does, and the sandbox offers the script
nothing else. It is a runtime for a JavaScript subset rather than a general JavaScript
implementation — the subset is named under [Language](#language) and the gaps are listed rather
than implied — and it is **not** a wrapper around an existing engine (there is no V8, QuickJS or
Node under it: the lexer, parser, compiler, VM, heap and built-ins are tandem source in `src/`).

## Installing it

The manifest is [`package.tdm`](package.tdm): `name = "hel"`, `entry = "src/index.tdm"`,
`compiler = "4.12.0"` (a floor, not a pin), `require = []`.

**Today hel installs from this repository by path, not from a catalog.** `loki add hel` is the
intended path and does not work yet, for two reasons that are outside this tree:

- `Unanimous-Inc/packages`, the catalog the manifest names, does not exist, so there is nothing to
  resolve `hel` to a tarball URL and sha256;
- tandem's package manager refuses the keys this manifest carries —
  `tandem pkg .` prints `package.tdm:4: unknown key 'compiler' (name, entry, deps)` on 4.12.0 and on
  main as of 24 Dec — which is
  [tandem#542](https://github.com/Unanimous-Inc/tandem/issues/542), open.

So a consumer writes the path by hand:

```tandem
# package.tdm of the consuming project
deps = ["../hel"]
```

and, inside tandem source, imports by relative path until the compiler's bare-name resolution
lands (`import { make, execute, host } from "../hel/src/index.tdm"`), and then as
`from "hel"`.

## Running it

```sh
make                                   # bin/hel, built with the tandem compiler
bin/hel run examples/hello.js          # run a program: {"ok":true,"type":"object","value":{...},"logs":[...]}
bin/hel eval 'return [1, 2, 3].map(n => n * 2);'
make test                              # the tandem cases in tests/, then tests/cross-process.sh
make test262                           # vendor the pinned test262 subset from a checkout, print the table
```

`make` needs a tandem compiler built from `main` (`4.13.0` is what the numbers here were measured
with) and a `clang` plus `llvm-link` of the same LLVM major; the build below used `clang-23` and the
system `llvm-link` 23.1.7. On a shared host pass `LOCK=/tmp/<file>` to serialise compiles.

The CLI has five commands: `run` (with `--suspend-to <state>`), `eval`, `resume` (with
`--answer <json>`), `state`, and `test262`. The hosts the CLI offers are `echo`, `double`,
`concat`, `boom` (a failure) and `ask` (the call that suspends a run).

## Using it from tandem

```tandem
import { make, execute, host, host_async, fail } from "../hel/src/index.tdm";

const hosts = new Map();
hosts.set("double", host((args: any[], call: any): any => Number(args[0]) * 2));
hosts.set("ask", host_async((args: any[], call: any): any => null));

const result = execute(make(hosts), "return double(21);");
println(result.get("ok"), result.get("value"));   // true 42
```

Results are a Map with these keys:

| key | meaning |
|---|---|
| `ok` | `true`, `false`, or `"suspended"` |
| `value` | the run's value, as JSON text, when `ok` is true |
| `type` | `number`, `string`, `boolean`, `array`, `object` or `null` |
| `error` | when `ok` is false: `kind`, `message`, `location` (`line`, `column`), `suggestions` |
| `logs` | what `console.log` wrote |
| `warnings` | reserved, always empty |
| `state` | when suspended: the host call and the snapshot bytes |

A host function takes the call's arguments as plain tandem values (numbers, strings, booleans,
tandem arrays for JS arrays, tandem Maps for JS objects) and answers one primitive, or `list([...])`
/ `object(map)` for a container, or `fail(kind, message)` to raise an error the program can catch.

## Suspending and resuming

`examples/resume.js` waits for an answer only the host can give:

```js
const greeting = echo("hello");
const answer = ask(1);
return [greeting, answer, answer * 2];
```

```
$ bin/hel run examples/resume.js --suspend-to /tmp/hel-state.bin
{"ok":"suspended","host":"host:ask","args":["1"],"bytes":9800,"state":"/tmp/hel-state.bin"}

$ bin/hel resume /tmp/hel-state.bin --answer 41
{"ok":true,"type":"array","value":["hello",41,82],"logs":[]}
```

Two processes, one run: the first exited with the run half-done, the second had never seen it and
finished it. The snapshot (`src/snapshot.tdm`) carries the source, the whole heap — objects, arrays,
scopes, closures — every frame with its program counter, operand stack and handler stack, and the
host call it stopped at. `tests/cross-process.sh` asserts exactly this transcript and `make test` runs
it. In-process resume is covered by `tests/suspension.tdm`.

## Confinement: what a program can reach, and where it is enforced

A program's global environment is built by `install_globals` in `src/builtins.tdm` and contains
only: `Math`, `JSON`, `console`, `Object`, `Array`, `String`, `Number`, `Boolean`, the error
constructors, `parseInt`, `parseFloat`, `isNaN`, `isFinite`, `NaN`, `Infinity`, `undefined` and
`globalThis`. There is no binding for a file, a socket, a process, a clock, a random source, `eval`
or `Function`, and the VM has no opcode that reaches one.

The only call that leaves the program is a host function: `call_value` in `src/vm.tdm` reaches
`host_call` in `src/index.tdm`, which invokes the tandem function the embedder registered and
nothing else. File or network access is therefore a grant the embedder makes by writing a host, never
something the script can reach on its own. The hosts the bundled CLI registers are `echo`,
`double`, `concat`, `boom` (a failure) and `ask` (the call that suspends a run); none of them
touches a file, a socket, a process or a clock. The CLI itself reads the program file and the state
file — that is host code, not a capability the program has.

`tests/confinement.tdm` pins both halves: `typeof fetch` is `"undefined"`, and calling `fetch`,
`require`, `process.exit` or `new Date()` fails with a `ReferenceError` naming the name.
`examples/no-ambient.js` tries the usual ambient doors on purpose; its first attempt ends the run
with:

```
$ bin/hel run examples/no-ambient.js
{"ok":false,"error":{"kind":"ReferenceError","message":"fetch is not defined","location":{"line":10,"column":1},"suggestions":[]},"logs":[]}
```

### Limits: what is enforced and what is not

- **Time: no wall-clock timeout, and no default instruction budget.** `bin/hel run` and
  `bin/hel eval` set no limit, so a script such as `while (true) {}` keeps running until it is
  killed from outside. An embedder can set a step budget with `prog.limit` before `execute`; the VM
  counts instructions in `rt.steps` and throws `RangeError: the run passed its step budget` once
  the count passes it. `src/test262.tdm` sets 4,000,000 steps per file. The budget is an ordinary
  JavaScript error, so a script that catches the `RangeError` in a loop is not stopped by it.
- **Memory: no limit.** `Heap` in `src/value.tdm` allocates cells without a cap, so a script that
  keeps allocating arrays or objects grows the host process until the host runs out of memory; hel
  does not refuse it first. A step budget also bounds allocation in a loop, since each iteration
  spends instructions. The runtime's only fixed bound here is call depth: 2,000 frames, after which
  a call throws `RangeError: Maximum call stack size exceeded` (`JSON.stringify` also refuses
  nesting deeper than 200).

## test262

Measured, not asserted. `script/vendor_test262.py` selects 62 directories from tc39/test262 at
`250f204f`, keeping a file only when its own frontmatter asks for nothing the subset lacks: a module,
an async test, a harness include beyond `test262/prelude.js`, a feature outside the subset, or a
construct outside the subset's boundary. That keeps **2380 of 3378 files**; the 998 left out
are counted by reason in [`test262/VENDORED`](test262/VENDORED). The files themselves are not
committed — `make test262` copies them from a local checkout.

The table below is `script/test262-table.sh` run against the tree at its 24 Dec build, one directory
per run with a 180 s cap, each judged by its own frontmatter (negative tests must fail in the phase
and with the error type they name). Areas below are the top two path segments; the per-directory
rows, with failure reasons, come from `bin/hel test262 test262/cases/<dir>`.

| area | pass | total | share |
|---|---:|---:|---:|
| built-ins/Array | 182 | 954 | 19.1% |
| built-ins/Math | 63 | 75 | 84.0% |
| built-ins/Object | 43 | 103 | 41.7% |
| built-ins/String | 136 | 401 | 33.9% |
| language/expressions | 250 | 316 | 79.1% |
| language/statements | 195 | 321 | 60.7% |
| **total** | **869** | **2170** | **40.0%** |

Two of the 62 selected directories are not in that total: `built-ins/Array/prototype/indexOf` and
`built-ins/Array/prototype/push` each hit the 180 s cap without printing a total. The per-area table
is regenerated with `make test262`.

`built-ins/Array` is the weak area and it is worth being precise about why. Arrays carry their
methods on the instance, `Array.prototype` is an empty object, and each array built-in accepts a
real array only (`as_array` checks the brand). So the tests that borrow a method through
`Array.prototype.slice.call(arrayLike)` fail, and all 46 `built-ins/Array/prototype/slice` tests
fail that way. The fractional-index crash that used to abort that directory is fixed: `norm_index`
now truncates toward zero before clamping, so `[1,2,3].slice(0.5, 2.5)` answers instead of aborting.

## Language

Implemented: arithmetic, comparison, equality, bitwise and logical operators; `let`/`const`/`var`
(function-scoped); blocks, `if`/`else`, `while`, `do`/`while`, `for`, `for`-`of`, `for`-`in`,
`break`/`continue` with labels; functions, closures, recursion, default and rest parameters, arrows;
object and array literals with spread; member and index access; `try`/`catch`/`finally`, `throw`;
`typeof`, `void`, `delete`; `new` for the built-in constructors and a program's own functions;
`await` at the host boundary; the string, array, number, object, Math and JSON methods listed in
`src/builtins.tdm`.

Named boundaries — each a `SyntaxError` or a `ReferenceError` that names the construct, not a silent
misparse: classes, generators, template literals, destructuring, regexp literals and `RegExp`,
`Symbol`, `BigInt`, `Proxy`/`Reflect`, modules, `eval`, `with`, `switch`, getters and setters,
`arguments`, async function syntax (a suspending host call is the async boundary), optional catch
binding, and per-iteration `let` bindings inside a loop whose closures capture the loop variable.

## Layout

```
src/lexer.tdm     tokens, escapes, JavaScript's whitespace and comment rules
src/parser.tdm    precedence-climbing parser with automatic semicolon insertion and positions
src/compile.tdm   bytecode compiler: scopes by name, try/finally handlers, the function table
src/opcodes.tdm   the instruction set
src/vm.tdm        frames, scopes, property access, the instruction loop, suspension
src/value.tdm     the value model (primitives + heap cells addressed by id) and the coercions
src/builtins.tdm  Math, JSON, Object, Array, String, Number and the method tables
src/snapshot.tdm  a run as bytes, and bytes as a run
src/index.tdm     the package surface: Program, host ABI, results, resume
src/main.tdm      the CLI
src/test262.tdm   the conformance runner and its table
tests/            tandem cases (make test) and the cross-process proof
examples/         runnable programs, including the one that tries every ambient door
```

## Licence

Proprietary, Unanimous Inc. All rights reserved. test262 files carry their own licence when vendored
(`test262/LICENSE.test262`).
