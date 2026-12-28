# CHESSAuthoring

Adds entries to a CHESS library from structured fields, so that nobody writes TOML by hand. Lab scientists use it
through the `add-strain`, `add-reagent`, `add-labware`, `add-instrument`, `add-labware-entry` and `correct-entry` skills of Claude Code (`.claude/skills/`). The manual is in
[docs/src/manual.md](docs/src/manual.md).

## Setting up a lab computer

1. Install Julia 1.12, Git, the GitHub command line tool and Claude Code.
2. Sign in to GitHub with an account that can read and write the repositories of your lab:

   ```bash
   gh auth login
   ```

   ```bash
   gh auth setup-git
   ```

3. Set the name and email that commits are made with (`git config --global user.name` and `user.email`).
4. Clone the CHESS repository and your lab's library into one folder. CHESSAuthoring is used from the clone, because the skills and the command-line script are files of the repository. `Pkg.add("CHESSAuthoring")` installs the package, but not those files. The lab library is the lab's own private repository; use its URL in place of `<lab library URL>`:

   ```bash
   git clone https://github.com/jensenlab/CHESS.git
   ```

   ```bash
   git clone <lab library URL>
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
julia --project=CHESSAuthoring CHESSAuthoring/bin/chess-author.jl collisions LIBRARY
julia --project=CHESSAuthoring CHESSAuthoring/bin/chess-author.jl catalog LIBRARY OUTPUT.html
julia --project=CHESSAuthoring CHESSAuthoring/bin/chess-author.jl create  DIRECTORY NAME [DEPENDENCY...]
```

`preview` changes nothing in the library. `check` is the audit of a library, and the only command that warns about
entries already in it. `collisions` lists the names the library shares with the libraries it loads. `catalog` builds
the searchable page of the library and the public libraries, and refuses to write it inside a git working tree.
`create` writes a new library package. `publish` merges through a pull request; `--push` merges locally and
pushes instead.

## Limits

- Entries can be added and have fields corrected, not renamed or removed. A list of tables, such as a reagent's
  products, is added to and not corrected.
- Labware, instrument products, heads and configurations are written from the fields of their data files and checked by
  the loader; a new liquid handler also needs a planner and writer, which are not data. A labware entry of an instrument model
  (`labware_entry`) is, and is written only with a source that names the person who tested it.
