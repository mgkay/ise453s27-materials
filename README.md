# ISE 453-002 Spring 2027: course materials

The course's Julia environment, the lecture files, and the course's tool. Homework, projects,
and study guides are handed out separately, in a private repository reached with a
university-managed GitHub account. Each student's own work lives in a third, also private.

## What is here

| Path | Holds |
|---|---|
| `Project.toml`, `Manifest.toml` | The Julia environment, pinned: the exact versions the lectures were run against |
| `<topic folder>/` | For each lecture posted so far, its prose (`<stem>.reading.md`) and its runnable code (`<stem>.student.jl`) |
| `_quarto.yml`, `_site/xref-index.json`, `_common/julia/apparatus.jl` | Files the tool reads to build a lecture's page |
| `tool/` | The course's tool, the dashboard in which the lectures, reviews, and work are opened |

The rendered lectures are on the course site, which is the reading copy. Lecture files appear
here as each lecture is posted; the folder starts nearly empty and fills as the course goes.

## Where this sits on a computer

Three folders side by side, none inside another:

```
ISE453/
  materials/    this repository, read only
  handouts/     what is assigned, read only
  work/         the student's own repository, written to
```

The tool lives in `materials/tool/` and finds the other two folders by their position beside
`materials/`. On Windows, double-click `make-shortcut.cmd` once; it makes an "ISE 453" shortcut
on the desktop and in the Start menu, which starts the tool with no window. `start.cmd` starts
it in a console window instead, for troubleshooting. On macOS, `bash src/start-mac.sh` starts
it, and `bash make-shortcut-mac.sh` makes an "ISE 453" app in `~/Applications`. The tool reads
the environment at the root of this repository through
`tool/course-environment.txt`. To install the environment, run
`julia --project=. -e "using Pkg; Pkg.instantiate()"` from inside `materials/`.

To pick up new material, run `git pull` from inside `materials/`.

## How this material was produced

These materials are written by **Michael G. Kay**. Claude Code was used as a drafting and
checking tool, which is stated here rather than left implicit. Nothing reaches this repository
without being reviewed and approved by the instructor, who is the author of record on every
commit.

The same standard applies to the course's students: an AI assistant may draft, the student
verifies, and the student is answerable for what is submitted.

## A note on the environment

`Project.toml` and `Manifest.toml` are the exact environment the lectures were run against, so
the numbers a student obtains match the numbers a lecture prints. They are pinned to this
offering and are not updated in place. Julia is not upgraded during the semester.
