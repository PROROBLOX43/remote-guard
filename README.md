# RemoteGuard

**Rate limiting + argument validation for Roblox RemoteEvents and RemoteFunctions — in one ModuleScript.**

Exploiters can fire any remote, with any arguments, as fast as they want. Most "infinite money", "server lag" and "kill all" exploits come from a server handler that trusted what the client sent. RemoteGuard sits in front of your handler and drops the bad calls before your code ever sees them.

```lua
local RemoteGuard = require(ReplicatedStorage.RemoteGuard)
local t = RemoteGuard.t

RemoteGuard.onServerEvent(remotes.BuyItem, {
	rate = { max = 3, per = 1 },                       -- 3 calls / second / player
	args = { t.oneOf("Sword", "Shield"), t.integer(1, 10) },
	kickAfter = 20,                                    -- optional auto-kick
}, function(player, itemName, amount)
	-- only runs with a real item name and a whole number from 1 to 10
end)
```

## What it blocks

- **Spam** — per-player, per-remote token-bucket rate limit
- **Wrong types** — `"string"`, `"number"`, `"boolean"`, `"Vector3"`, any class name like `"BasePart"`, with `?` for optional
- **NaN and infinity** — `0/0` and `math.huge` pass a plain `typeof(x) == "number"` check and break maths, positions and DataStores. RemoteGuard rejects them everywhere (numbers, Vector3, CFrame)
- **Huge strings** — strings are capped at 1000 characters by default
- **Extra arguments** — calls with more arguments than you declared are rejected
- **Bad tables** — `t.array(item, maxLength)` rejects dictionaries, holes and oversized arrays
- **Instances from the wrong place** — `t.descendantOf(workspace.Shops, "BasePart")`

## Install

**Option A — copy the file:** create a ModuleScript named `RemoteGuard` in `ReplicatedStorage` (or `ServerScriptService`) and paste in [`src/RemoteGuard.luau`](src/RemoteGuard.luau).

**Option B — Rojo:** copy `src/RemoteGuard.luau` into your project.

It only runs on the server. No dependencies.

## API

### `RemoteGuard.onServerEvent(remote, options, handler) -> RBXScriptConnection`
### `RemoteGuard.onServerInvoke(remoteFunction, options, handler)`

Rejected `RemoteFunction` calls return `options.rejectValue` (default `nil`).

### Options

| Option | Type | Default | What it does |
|---|---|---|---|
| `args` | `{ spec }` | no check | One spec per argument (see below) |
| `rate` | `{ max, per }` | no limit | Allow `max` calls every `per` seconds per player |
| `maxStringLength` | number | 1000 | Cap for `"string"` shorthand args |
| `allowExtraArgs` | boolean | false | Accept more args than declared |
| `kickAfter` | number | never | Kick after this many invalid calls (rate-limit hits don't count — lag causes bursts) |
| `kickMessage` | string | generic | Kick message |
| `onViolation` | `(player, reason)` | — | Called on every rejected call |

`RemoteGuard.onAnyViolation = function(player, remoteName, reason) end` — one global hook for logging.

### Arg specs

| Spec | Accepts |
|---|---|
| `"string"` / `"number"` / `"integer"` / `"boolean"` | that type (finite numbers only, capped strings) |
| `"Vector3"` / `"CFrame"` | finite values only |
| `"Instance"`, `"BasePart"`, `"Tool"`, … | an Instance that `:IsA()` the class |
| `"any"` | anything |
| `"number?"` (any spec + `?`) | that type or `nil` |
| `t.number(min, max)` / `t.integer(min, max)` | ranged numbers |
| `t.string(maxLen, minLen)` | string with length limits |
| `t.oneOf(a, b, c)` | exactly one of these values |
| `t.instanceOf("Part")` | Instance of a class |
| `t.descendantOf(folder, class?)` | Instance inside `folder` |
| `t.vector3(maxMagnitude)` / `t.cframe()` | finite vectors / CFrames |
| `t.array(spec, maxLength)` | array of items matching `spec` |
| `t.optional(spec)` | spec or `nil` |
| `function(value) return ok, reason end` | your own check |

### Helpers

`RemoteGuard.checkArgs(options, ...)` · `RemoteGuard.getViolations(player)` · `RemoteGuard.resetViolations(player)`

## Validation is not game logic

RemoteGuard makes sure the *data* is sane. You still check the *rules*: does the player have enough money, are they close enough to the block they are placing, is the item unlocked? See [`examples/ShopServer.server.luau`](examples/ShopServer.server.luau) for a full example.

## Tests

Put `RemoteGuard` in `ReplicatedStorage`, then run [`tests/RemoteGuard.spec.luau`](tests/RemoteGuard.spec.luau) from the Studio command bar. It prints `RemoteGuard: N passed, 0 failed`.

## License

MIT © QuartzGamesStudios
