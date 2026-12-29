# Agent Pet Sources

Atoll no longer generates default or placeholder pets. Pet visuals come from Codex's own selection and the Codex pet package format.

## Codex selection

When an agent uses **Follow Codex pet**, Atoll reads `selected-avatar-id` from `~/.codex/config.toml` (or `$CODEX_HOME/config.toml`). The `custom:` prefix is stripped to locate a local package in `~/.codex/pets/<id>`.

Codex's official built-in pets are supported by id: `codex`, `dewey`, `fireball`, `rocky`, `seedy`, `stacky`, `bsod`, and `null-signal`. Their spritesheets are downloaded on demand from:

```text
https://persistent.oaistatic.com/codex/pets/v1/<spritesheet-name>
```

Downloaded sheets are cached under `~/Library/Application Support/Atoll/AgentPets/BuiltIn/<id>/`.

## Local pet packages

Installed Codex pets live in `~/.codex/pets/<id>/` and contain:

```text
~/.codex/pets/<id>/
├── pet.json
└── spritesheet.webp
```

`pet.json` uses fields from the Codex pet contract, including `id`, `displayName`, `description`, and `spritesheetPath`. Atoll detects spritesheet dimensions automatically: an 8-column grid with 192 × 208 cells, covering both the 8 × 9 and 8 × 11 layouts.

## codex-pets.net

**Settings › Agents › Browse codex-pets.net** queries `https://codex-pets.net/api/pets` and installs packages by downloading the site's zip archive. The archive is validated and installed to `~/.codex/pets/<id>/`; only `pet.json` and its referenced spritesheet are copied. Downloads are restricted to HTTPS URLs on `codex-pets.net` (and its subdomains).

Existing Codex pet selections are preserved. Per-agent overrides use the same installed pet ids, and clearing an override returns that agent to Codex's selected pet.
