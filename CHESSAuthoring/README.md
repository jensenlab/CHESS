# CHESSAuthoring

Adds entries to a CHESS library from structured fields, so that nobody writes TOML by hand. Lab scientists use it
through the `add-strain` and `add-reagent` skills of Claude Code (`.claude/skills/`). The design is in
[docs/design/library-authoring.md](../docs/design/library-authoring.md).

## Setting up a lab computer

1. Install Julia 1.12, Git, the GitHub command line tool and Claude Code.
2. Sign in to GitHub with an account in the `jensenlab` organization:

   ```bash
   gh auth login
   ```

   ```bash
   gh auth setup-git
   ```

3. Set the name and email that commits are made with (`git config --global user.name` and `user.email`).
4. Clone both repositories into one folder:

   ```bash
   git clone https://github.com/jensenlab/CHESS.git
   ```

   ```bash
   git clone https://github.com/jensenlab/lab-library.git
   ```

5. In the CHESS folder, install the package's dependencies:

   ```bash
   julia --project=CHESSAuthoring -e 'using Pkg; Pkg.instantiate()'
   ```

6. Start Claude Code in the CHESS folder and ask to add a strain or a reagent.

The first preview on a computer takes a few minutes while the libraries compile.

## Commands

The skills run these. `LIBRARY` is the folder of the library's clone.

```
julia --project=CHESSAuthoring CHESSAuthoring/bin/chess-author.jl search  LIBRARY TERM...
julia --project=CHESSAuthoring CHESSAuthoring/bin/chess-author.jl preview LIBRARY SPEC.json
julia --project=CHESSAuthoring CHESSAuthoring/bin/chess-author.jl publish LIBRARY SPEC.json TOKEN
julia --project=CHESSAuthoring CHESSAuthoring/bin/chess-author.jl check   LIBRARY
```

`preview` changes nothing in the library. `check` is the audit of a library, and the only command that warns about
entries already in it. `publish` merges through a pull request; `--push` merges locally and
pushes instead.

## Limits

- Entries can be added, not corrected or removed.
- Labware and instruments are not covered yet.
