# Contributing

A personal NixOS configuration, published so that others can reuse it. Bug
reports and pull requests are welcome; `main` is the only supported version,
and anything exploitable goes through private reporting as described in
[SECURITY.md](SECURITY.md).

## Before a pull request

```sh
bash tests/audit-regressions.sh   # needs git and rsync; no root, no Nix
shellcheck --severity=warning scripts/*.sh tests/*.sh
nix fmt                           # nixfmt, shfmt and prettier through treefmt
nix build --no-link .#checks.x86_64-linux.formatting \
  .#checks.x86_64-linux.pre-commit .#checks.x86_64-linux.example-hosts
```

The `nix` commands need flakes enabled. The last one is CI's quick job: it
checks formatting, runs the pre-commit hooks (nixfmt, statix, shellcheck) and
evaluates every example host without building it. CI then builds the full
system closure of each example in its own job; build the one your change
affects with `nix build --no-link .#checks.x86_64-linux.example-<name>`.
`nix flake check` runs the same checks but also builds every closure, which
takes long.

`nix develop`, or direnv with the committed `.envrc`, installs those hooks for
your own commits.

## Conventions

- English in code, comments and documentation.
- Host directories stay out of this repository (see `hosts/README.md`). A new
  kind of machine gets a host file with made-up values under `examples/`, and
  CI builds it.
- A fix to the scripts, the workflows or a hardening setting comes with a
  check in `tests/audit-regressions.sh` where one is possible.
- GitHub Actions are pinned to a commit SHA, and a downloaded tool to a
  version and its SHA-256 (see `.github/workflows/secret-scan.yml`).
- Commit subjects are short and imperative; one topic per pull request.
