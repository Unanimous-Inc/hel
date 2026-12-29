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

The manifest is [`package.tdm`](package.tdm) (metadata: `name = "hel"`,
`version = "0.1.0"`, `source = "Unanimous-Inc/hel"`, `compiler = "4.12.0"`, the `loki.toon`
pointer) plus [`loki.toon`](loki.toon) (install information: `entry: src/index.tdm`, `deps`,
`require`, `catalog`, the `hel` binary target).

hel is published in the catalog, so a consumer's project installs it by name:

```sh
loki add hel          # resolves hel 0.1.0 from the catalog into loki.lock and the store
loki install          # fetches the locked tarball, writes the module shim
loki verify           # ok hel 0.1.0
```

`script/install-check.sh` is that check in a clean temporary project (`LOKI_CATALOG` points it at
another catalog). The bare import resolves through `LOKI_PREFIX`, so the tandem that builds the
consumer has to know that variable and has to accept hel's sources.

The installed package is the runtime library: `import { make, execute, host } from "hel"`
resolves to `src/index.tdm`. The package declares a `binary` target for the CLI
(`src/main.tdm`), so `loki build` in this checkout writes `build/dev/hel/hel/src-main.bin`; there
is no `bin` entry, because a catalog tarball carries sources only and an install has no artefact
to link. A consumer adds this checkout as a path dependency to work against a local tree:

```sh
loki add ../hel
```

A consumer never writes the package's layout by hand: the manifest names the entry module, and
tandem source imports the package by its bare name:

```tandem
import { make, execute, host } from "hel";
```

## Running it

```sh
make                                   # bin/hel, built with the tandem compiler
bin/hel run examples/hello.js          # run a program: {"ok":true,"type":"object","value":{...},"logs":[...]}
bin/hel eval 'return [1, 2, 3].map(n => n * 2);'
bin/hel install left-pad@1.3.0         # fetch one pure package into the cache (see Packages)
make test                              # the tandem cases in tests/, then packages.sh, dependencies.sh and cross-process.sh
make test262                           # vendor the pinned test262 subset from a checkout, print the table
```

`make` needs a tandem compiler built from `main` (`4.13.0` is what the numbers here were measured
with) and a `clang` plus `llvm-link` of the same LLVM major; the build below used `clang-23` and the
system `llvm-link` 23.1.7. On a shared host pass `LOCK=/tmp/<file>` to serialise compiles.

The CLI has six commands: `run` (with `--suspend-to <state>`), `eval`, `install`, `resume` (with
`--answer <json>`), `state`, and `test262`. The hosts the CLI offers are `echo`, `double`,
`concat`, `boom` (a failure) and `ask` (the call that suspends a run).

## Using it from tandem

```tandem
import { make, execute, host, host_async, fail } from "hel";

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
`examples/no-ambient.js` tries the usual ambient doors on purpose, catches each failure and
reports it:

```
$ bin/hel run examples/no-ambient.js
{"ok":true,"type":"array","value":["ReferenceError: fetch is not defined","ReferenceError: require is not defined","ReferenceError: process is not defined","ReferenceError: Date is not defined"],"logs":[]}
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

## Packages: `install("name@range")`, resolved and locked

A script can bring in a pure npm package with one line:

```js
const greet = install("hello-pkg@^1.0.0");
return greet("hel");
```

`install` is a plain global the CLI defines when the program calls it. A specifier is a string
literal `name` or `name@range` (a scoped name keeps its leading `@`; a bare name means any
published version); a computed specifier is not resolved before the run. `run` and `eval` resolve
every literal `install("...")` in the source before starting, so a lockfile next to the script
(default `hel.lock` beside a `run` file, or `--lock <file>`) is written or honoured before the
program runs. `bin/hel install name@range` does the same resolution and fills the store without
running a script, writing `hel.lock` in the current directory unless `--lock` names one.

**The fetch, the resolver and the store are the host's.**
The registry defaults to `https://registry.npmjs.org` and can be changed with `--registry` or
`HEL_REGISTRY`. For every package name the resolver asks the catalog for its packument
(`<registry>/<name>`, every published version with its `dist.integrity`, `dist.tarball` and
dependency ranges), chooses one version per name, fetches the tarballs, checks their sha512, reads
the `package.json` inside each, and only then stores them. The script itself never touches the
network: a package's `require` reaches only the dependencies it declared in the resolved graph,
and every package runs in the same VM as the script.

**Ranges and the resolver.** Ranges understood are exact versions, caret (`^1.2.3`), tilde
(`~1.2.3`), x-ranges (`1`, `1.2`, `1.2.x`, `*`), comparisons (`>=`, `>`, `<=`, `<`,
`=`), hyphen ranges and `||` alternatives, with npm's prerelease rule (a prerelease matches
only an alternative that names a prerelease on the same major.minor.patch). The resolver takes the
highest version that satisfies every range in the graph, backtracks when a choice makes another
range impossible, and allows dependency cycles. One version of a name is chosen per graph — nested
duplicate versions are not supported, so conflicting ranges fail with
`PackageError: cannot resolve dependencies: no version of <name> satisfies ...`. A resolution
failure, an unknown package or an ineligible package in the graph refuses the whole run and writes
nothing to the store or the lockfile. The limits here are deliberate: only `dependencies` are
followed (`optionalDependencies` are refused, `peerDependencies` are ignored), there are no
overrides, aliases, dist-tags, git, file or workspace specifiers, and the highest satisfying
version is chosen without consulting publish dates.

**Eligibility: a package pure enough to live in the sandbox.** A package in the graph is installed
only when all of these hold; otherwise `install` fails with a `PackageError` naming the reason,
nothing is written to the store or the lockfile, and the script does not run.

- `package.json` has the same `name` and `version` as the resolved package.
- No install-time lifecycle script: `preinstall`, `install`, `postinstall` or `prepare` is absent
  or empty in `scripts`. The installer never executes package code, so a package cannot write a
  config file at install time.
- No native addon: no `gypfile: true`, no `binding.gyp`, no `.node` file in the tarball.
- Dependencies are declared as name-to-range strings with parseable ranges; `optionalDependencies`
  are absent or empty.
- A CommonJS JavaScript entry: `main` (or `index.js`) ends `.js` or `.cjs` and exists in the
  tarball, and `package.json` does not set `type: module`. ESM entries (`.mjs` or `type: module`)
  and raw TypeScript entries (`.ts`) are refused. A TypeScript-written package whose published
  `main` is its compiled JavaScript — the normal npm shape — is eligible; hel does not transpile.
- The tarball's sha512 matches the integrity the registry (or the lock) declared. A mismatch fails
  loudly, `integrity mismatch for name@version`, and stores nothing.

The installed entry also has to fit hel's language subset (see [Language](#language)): classes and
the other named boundaries are refused by the compiler at run time, not silently misread. There is
no automatic install of packages the script references as bare names.

**The lockfile (`hel.lock`) is deterministic and honoured.** It is plain JSON pinned to exact
versions: `lockfile: 1`, a sorted `roots` list (`spec`, resolved `name`, `version`, `integrity`)
and a sorted `packages` list (`name`, `version`, `integrity`, `tarball`, `entry`, and its
`dependencies` ranges). Two resolutions of the same graph produce the same bytes. A later run whose
roots match the lock's roots reads the lock, checks that each root's range still contains the locked
version and that every edge is satisfied by the locked versions, and then asks the catalog for
nothing; missing packages are fetched from the lock's tarball URL and verified against its
integrity. A different root set, a deleted or unreadable lock, or `--relock` resolves fresh and
rewrites the lock (only after every package passed). With `--offline` (or `HEL_OFFLINE=1`) nothing
is fetched: a matching lock plus the shared store answers, and a miss or a lockless run is refused
with "cache miss ... offline mode is on". The lock does not record a tree digest — the entry hash
in the store and the tarball's sha512 are the verified facts.

**The shared store** lives on the sandbox host at `~/.cache/hel/store` (`--store <dir>`, `--cache`
as an alias, or `HEL_STORE`; `HEL_PACKAGE_CACHE` is still read as a fallback). An entry is keyed by
all three facts — name, version and the sha512 integrity — at
`<store>/<name>/<version>/<algorithm>-<hex digest>/`, holding `entry.js`, the package's
`package.json` and `meta.json`. A lookup rehashes `entry.js` and compares it with `meta.json`; a
damaged or missing entry is a miss, so a later run refetches instead of serving damaged code. The
store is shared by every program, lockfile and registry on the machine and is never evicted — it
grows with every distinct name/version/integrity installed.

**Confinement is enforced by the sandbox, not by trusting the package.** The installer grants the
package no host function: its wrapper appends a function per package plus `install(spec)` to the
program, and each package receives only `module`, `exports` and a `require` that resolves the
dependencies the lock says it has. There is no binding for `fetch`, `require` of a host module,
`fs`, `process`, `child_process`, `env`, `WebSocket` or `XMLHttpRequest` anywhere in the VM, so
a package that tries any of them — including through `globalThis` — fails with a `ReferenceError`
or `TypeError` naming the missing name. `tests/packages.sh` installs a package that attempts each
door (host filesystem via `require("fs")` and `fs.readFileSync`, network via `fetch`, process
spawn via `child_process.spawn`, environment via `process.env` and `env.get`) and asserts every
attempt is refused, that the test's `HEL_SECRET` value never appears in the output, and that a
package's `postinstall` script never runs. `tests/packages.sh` and `tests/dependencies.sh` also
prove the lock and the store: a second run against a lock asks the registry for nothing, a tampered
store entry is refetched from the locked tarball, a cached run still answers after the registry is
stopped, the resolver backtracks from a conflicting highest version, a cycle runs, an ineligible
transitive dependency refuses the graph, and a lock holds a version against a newer publication
until `--relock`.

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
rows, with failure reasons, come from `bin/hel test262 test262/cases/<dir>`. The Array row was
re-measured on 28 Dec on the hole-fallthrough tree at 1-minute load 10: pop 18/19,
join 12/16, reverse 10/12, concat 8/14, isArray 20/23, forEach 128/176, filter 158/213,
reduce 174/247, map 145/188 and slice 43/46 (both complete inside the cap). The Object row was
re-measured on 28 Dec on the descriptor tree at 1-minute load 7–9: assign 6/18, entries 6/11,
is 13/14, keys 39/49, values 6/11. The other rows are the 24 Dec baseline.

| area | pass | total | share |
|---|---:|---:|---:|
| built-ins/Array | 716 | 954 | 75.1% |
| built-ins/Math | 63 | 75 | 84.0% |
| built-ins/Object | 70 | 103 | 68.0% |
| built-ins/String | 136 | 401 | 33.9% |
| language/expressions | 250 | 316 | 79.1% |
| language/statements | 195 | 321 | 60.7% |
| **total** | **1430** | **2170** | **65.9%** |

Two of the 62 selected directories are not in that total: `built-ins/Array/prototype/indexOf` and
`built-ins/Array/prototype/push` each hit the 180 s cap without printing a total. The per-area table
is regenerated with `make test262`.

`built-ins/Array` is still the weak area, and the shape of the gap changed. The methods now live on
`Array.prototype`, which is itself an array, arrays inherit from it, and every method accepts an
array-like receiver — an object with a `length` and indexed properties, or a string — so
`Array.prototype.slice.call(arrayLike)`, `Array.from(arrayLike)` and the rest work the way the
reference defines them. Properties carry descriptors and accessors, built-in methods are
non-enumerable, and array holes — an elided literal element, a deleted slot, a slot a growing length
left — are preserved: they are in the `length` but have no property, the methods skip them and
`Object.keys` does not list them. A hole still reads through the prototype chain, so with
`Array.prototype[4] = 5` an array with no element 4 answers 5 to `a[4]`, `"4" in a` and the
methods, and a callback argument that is neither a function nor `undefined` throws `TypeError`
before any element is visited (`map`, `filter`, `forEach`, `some`, `find`, `reduce`, `flatMap`,
`sort`'s comparator and `Array.from`'s mapfn). What remains: `Symbol.isConcatSpreadable` and `Symbol.species` are
not supported, and `keys`, `values` and `entries` answer arrays rather than iterators. The
fractional-index crash that used to abort the slice directory is fixed: `norm_index` truncates
toward zero before clamping, so `[1,2,3].slice(0.5, 2.5)` answers instead of aborting. An array's own
`length` is a uint32:
setting it to a negative number, a fraction, `NaN` or anything above 2^32 - 1 throws `RangeError`
("Invalid array length"), and `new Array(n)` refuses the same values. An array-like's `length` is
clamped to 2^53 - 1, and the methods that size their result array up front — `map`, `slice`,
`splice` and `Array.from` — throw `RangeError` above 2^32 - 1 before allocating or calling back.
Keys from 2^32 - 1 up are plain properties, not array indices. What still caps `push` and `indexOf`
is the dense representation: arrays store a slot for every index below `length`, so
`x.length = 4294967295` and `a[4294967294] = 2` fill four billion slots (each a hole, but a stored
one) instead of a sparse map; `map`'s `15.4.4.19-8-c-ii-1` runs past the runner's step budget on a
million-element array.

## Language

Implemented: arithmetic, comparison, equality, bitwise and logical operators; `let`/`const`/`var`
(function-scoped); blocks, `if`/`else`, `switch`/`case`/`default` (strict equality, fallthrough and
`break`), `while`, `do`/`while`, `for`, `for`-`of`, `for`-`in`, `break`/`continue` with labels;
functions, closures, recursion, default and rest parameters, arrows; object and array literals with
spread; member and index access; `try`/`catch`/`finally`, `throw`; `typeof`, `void`, `delete`; `new`
for the built-in constructors and a program's own functions; `await` at the host boundary; template
literals with `${}` interpolation, nesting and escapes; the string, array, number, object, Math and
JSON methods listed in `src/builtins.tdm`. Array methods live on `Array.prototype` (itself an array)
and accept any array-like receiver — an object with a `length` and indexed properties, or a string —
so `Array.prototype.slice.call(arrayLike)` works. `Object.prototype` is the root of the chain
(`hasOwnProperty`, `toString`, `valueOf`, `isPrototypeOf`, `propertyIsEnumerable`,
`toLocaleString`); objects, arrays, errors, `Math` and `JSON` inherit it, and `Object.create(null)`
has no prototype. `String.prototype`, `Number.prototype` and `Boolean.prototype` are real objects
carrying their methods (non-enumerable, writable, configurable) and a `constructor` link, with
`Object.prototype` above them; a primitive reads properties through its prototype, so
`"abc".charAt`, `Object.getPrototypeOf("abc")` and a property or getter added to `String.prototype`
all work, and an array method called on a primitive (`Array.prototype.filter.call(false, cb)`) sees
the `length` and indices its prototype defines. An array method's receiver is read the way the
reference reads it: `length` and the elements may be inherited or come from a getter (the getter
runs with the receiver as `this`), and a function object is an array-like whose `length` is its
parameter count. `new Boolean`, `new Number` and `new String` build wrapper objects (the plain
calls still convert). `delete` removes an own property and answers the reference's boolean: an array
index leaves a hole (in the `length`, no property), an array's `length` and a string's index or
`length` cannot be deleted, an inherited property is left alone, a declared name answers `false`,
and a null or undefined receiver throws `TypeError`.

Properties carry descriptors: `Object.defineProperty` and `Object.defineProperties` store `writable`,
`enumerable` and `configurable` (a property they create defaults to all three false, a redefinition
keeps the attributes the descriptor leaves out, and an incompatible redefinition of a
non-configurable property throws `TypeError`), and `Object.getOwnPropertyDescriptor` reports them
along with `get`/`set` for an accessor. Accessor properties created that way run their getter and
setter with the receiver as `this`, whether own or inherited; a write to a non-writable property or
a getter-only accessor is ignored in sloppy mode and throws `TypeError` in strict mode. The reads
that walk own properties honour the attributes: `Object.keys`, `values`, `entries`, `assign`,
`JSON.stringify` and `for-in` visit enumerable properties only and invoke getters,
`Object.getOwnPropertyNames` lists every own property including non-enumerable ones and accessors,
and `propertyIsEnumerable` answers from the attribute. Built-in methods, constants and
`constructor`/`prototype` links are non-enumerable, so `Object.keys(Array.prototype)` is empty. An
array's `length` is writable, non-enumerable and non-configurable, and `defineProperty` on it can
resize the array or make it read-only. Attributes and accessors survive a snapshot. One divergence
remains: an accessor created between two data properties is listed after the data properties,
because accessors live in their own table beside the data properties.

Object integrity follows from the same attributes. `Object.preventExtensions` stops new properties
(a sloppy add is ignored, a strict add or a `defineProperty` on a new key throws `TypeError`),
`Object.seal` also makes every own property non-configurable, and `Object.freeze` makes every data
property read-only too (an array's `length` goes read-only with it); all three return the object
and work on arrays and accessors. `Object.isExtensible`, `Object.isSealed` and `Object.isFrozen`
answer from the same flags, and treat a primitive as already frozen, sealed and non-extensible.
`delete` honours the `configurable` attribute: it refuses a non-configurable data property or
accessor, and drops a configurable one. The extensible flag survives a snapshot.

Named boundaries — each a `SyntaxError` or a `ReferenceError` that names the construct, not a silent
misparse: classes, generators, destructuring, regexp literals and `RegExp`, `Symbol`, `BigInt`,
`Proxy`/`Reflect`, modules, `eval`, `with`, getter and setter syntax in object literals (accessor
properties are created with `Object.defineProperty`), `arguments`, async function syntax
(a suspending host call is the async boundary), optional catch binding, and per-iteration `let`
bindings inside a loop whose closures capture the loop variable.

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
src/packages.tdm  pure-package eligibility, registry fetch, integrity check and shared store
src/semver.tdm    versions and npm-shaped ranges for the resolver
src/resolver.tdm  the resolver, lockfile read/write and graph assembly
src/main.tdm      the CLI
src/test262.tdm   the conformance runner and its table
tests/            tandem cases (make test), the package and dependency proofs, and cross-process
examples/         runnable programs, including the one that tries every ambient door
```

## Licence

Proprietary, Unanimous Inc. All rights reserved. test262 files carry their own licence when vendored
(`test262/LICENSE.test262`).
