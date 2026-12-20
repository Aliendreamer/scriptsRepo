# scriptsRepo

Small scripts and snippets I reuse across personal and work projects. Most are
meant to be copied into a project or run from here. Nothing to build or install,
except the shared Docker stack.

- [Shared dev stack (`docker/`)](#shared-dev-stack-docker)
- [Bash (`bash/`)](#bash-bash)
- [Git hooks (`husky/`)](#git-hooks-husky)
- [GraphQL (`graphql/`)](#graphql-graphql)
- [JavaScript snippets (`js/`)](#javascript-snippets-js)

## Shared dev stack (`docker/`)

One compose file with the infrastructure my projects share: Postgres, Redis,
Keycloak, Ollama, Qdrant, Grafana, Langfuse and more. Start only the groups you
need, from any directory:

```bash
ln -s "$PWD/docker/devinfra" ~/.local/bin/devinfra   # once
# once: create docker/config.conf (users, passwords, default groups)
devinfra up                                         # core + default groups
devinfra up obs                                     # add a group for now
```

`docker/config.conf` is git-ignored; its template is in the docker README.

Setup, groups, addresses and how to connect a project:
**[docker/README.md](docker/README.md)**.

## Bash (`bash/`)

| Script | What it does | Usage |
| --- | --- | --- |
| `commit.sh` | `git add -A`, commit with the arguments as the message, then push (sets upstream on a new branch). | `commit.sh fix: typo in header` |
| `cleargit.sh` | ⚠️ Force-deletes every local branch except `master` and `develop`. | `cleargit.sh` |
| `endlinesgit.sh` | ⚠️ Turns off `core.autocrlf`, re-reads the index and `git reset --hard`. Uncommitted changes are lost. | `endlinesgit.sh` |
| `killservice.sh` | `kill -9` whatever listens on a port (default 3000). | `killservice.sh 5173` |
| `elasticbackup.sh` | Dumps an Elasticsearch index (mapping + data) with `elasticdump`, gzips it, checks the doc count. | `elasticbackup.sh my_index` |
| `fix_sql_wsl.sh` | ⚠️ Rewrites `/etc/ssl/openssl.cnf` (sudo) to allow TLS 1.2 at `SECLEVEL=0`, for old servers (e.g. SQL Server) WSL refuses. Backs up to `openssl_bkp.cnf` first. | `fix_sql_wsl.sh` |
| `setupEnvFile.sh` | Sets the `REACT_APP_*` values in `./.env` for a production build: opco, environment, language. | `setupEnvFile.sh bulgaria production en` |

`elasticbackup.sh` settings come from env vars: `ES_URL` (default
`http://127.0.0.1:9200`), `LIMIT`, `CONCURRENCY`, `SCROLLTIME`, `RETRIES`,
`RETRY_DELAY`, `DEBUG=1`, `TIMESTAMP`. It needs `elasticdump`, `curl` and
`gzip`.

## Git hooks (`husky/`)

| Hook | What it does |
| --- | --- |
| `pre-push.sh` | Blocks a push from a branch whose name has non-ASCII (e.g. Cyrillic) characters. |

Copy it to the project's `.husky/pre-push`.

## GraphQL (`graphql/`)

Node scripts that query a GraphQL endpoint's schema. Set the URL in the file
(it's a placeholder, `xxx`) and run with `node` (Node 18+ for `fetch`).

| Script | Output |
| --- | --- |
| `schemaIntrospection.js` | `schema.json`: the full introspection result (types, fields, args, enums, directives). |
| `generatePossibleTypes.js` | `possibleTypes.json`: union and interface members, for Apollo Client's `possibleTypes`. |

## JavaScript snippets (`js/`)

Algorithm snippets and tricks to copy, not modules to import.

| File | What |
| --- | --- |
| `bfs.js`, `dfs.js` | Breadth- and depth-first graph traversal, iterative and recursive. |
| `concatingNumbersTrick.js` | Concatenate two numbers with math instead of strings (`a * 10^digits(b) + b`). Halved my run time on AoC 2024 day 7. |
| `greatestcommondivider.js` | Greatest common divisor (Euclid). |
| `safemodoperation.js` | Modulo that is never negative: `mod(-1, 5) === 4`. |
| `indexInArray.js` | Wrap an index around an array's length. |
| `vscodedebuglaunch.json` | VS Code launch configs: attach to Node in Docker or nodemon on 9222, launch a file. |

## Checks

There's no build or CI. Before committing a change:

```bash
bash -n script.sh && shellcheck script.sh   # bash
node --check file.js                        # js
docker/test-profiles.sh                     # docker stack
```
