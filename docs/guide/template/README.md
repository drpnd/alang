# wc: a starting point for a program in alang

Counts the lines, words and bytes of its standard input and prints them
as JSON:

```bash
. ~/.alang/env.sh
bash build.sh
printf 'hello world\n' | build/wc       # {"lines":1,"words":2,"bytes":12}
bash tests/run.sh
```

| Path | |
|---|---|
| `AGENTS.md` | what a coding agent must read and keep to |
| `build.sh` | builds `build/wc`; options go to `dfvm-as` (`--target=linux --x86-64`) |
| `src/main.al` | `main`: reads the input, prints the JSON |
| `src/count.al` | the counting over a `[u8]`, a function with three results, and its tests (`test fn`) |
| `tests/run.sh` | builds and runs every `tests/*.al`, the program on `tests/main.in`, and the `test fn`s of `src/` (`parser --test`) |
| `lib` | a link to `$ALANG_HOME/lib`, made by `build.sh` |

To start a project from it:

```bash
cp -R ~/projects/alang/docs/guide/template ~/projects/myapp
cd ~/projects/myapp && git init
```

Then rename `wc`, replace `src/` and `tests/`, and keep `AGENTS.md` (add
what is particular to your project). The guide is
`~/projects/alang/docs/guide/README.md`, and as HTML pages
`~/.alang/doc/index.html`.
