# Extensions — Claude Code Context

## Structure
Each extension follows a standard layout:
- `package.json` — package metadata and scripts
- `openclaw.plugin.json` — plugin manifest (capabilities, activation events)
- `index.ts` — entry point

## Dependencies
- `openclaw` goes in **`devDependencies`** as `workspace:*` — **never** in `dependencies`.
- Runtime deps must be in `dependencies` — `npm install --omit=dev` runs at install time.

## Plugin SDK
- Exported from `src/plugin-sdk/index.ts`. Import types and helpers from there.

## Testing
- Vitest — colocated `*.test.ts` files next to source.
- Run with `pnpm test` from the repo root.

## Adding a New Extension
1. Scaffold the directory with `package.json`, `openclaw.plugin.json`, and `index.ts`.
2. Update `.github/labeler.yml` with a path matcher for the new extension.
3. Create matching GitHub labels for the new extension.
