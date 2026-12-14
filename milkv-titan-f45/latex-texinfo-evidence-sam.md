# latex-texinfo-docs skill: measured corrections (2026-12-14, Fedora 45 riscv64 / Milk-V Titan)

All commands run under /tmp/docprobe. TeX tooling became available mid-session, so both the
TeX-absent and TeX-present halves are measured, not inferred.

## 0. Installed versions (supersedes any version claim in the skill)

```
$ makeinfo --version | head -1
texi2any (GNU texinfo) 7.3
$ rpm -q texinfo texinfo-tex
texinfo-7.3-3.fc45.riscv64
texinfo-tex-7.3-3.fc45.riscv64
$ pdflatex --version | head -2
pdfTeX 3.141592653-2.6-1.40.29 (TeX Live 2026)
kpathsea version 6.4.2
$ latexmk --version | head -2
Latexmk, John Collins, 9 March 2026. Version 4.88
$ texindex --version | head -1
texindex (GNU texinfo) 7.3
```
Also: LaTeX2e <2025-11-01>, L3 <2026-03-20>, texinfo.tex version 2025-12-23.13,
poppler-utils-26.08.0 (so pdftotext/pdfinfo exist), engines pdflatex/xelatex/lualatex/latex all
present. Skill's "texi2any (GNU texinfo) 7.3" is CORRECT and current.

---

## P1 - CORRECT the headline "exit 0, no PDF" trap: it is broader, and there is a worse sibling

### P1a. The silent-success class covers --pdf, --dvi, --ps, --dvipdf (all four), not just --pdf

```
$ command -v texi2dvi        # absent (TeX not yet installed)
$ makeinfo --pdf -o src.pdf src.texi; echo "rc=$?"; ls src.pdf
rc=0                          # stderr: Can't exec "texi2dvi": No such file or directory at /usr/bin/makeinfo line 2416.
ls: cannot access 'src.pdf': No such file or directory
$ makeinfo --dvi -o src.dvi src.texi; echo "rc=$?"   # rc=0, no src.dvi
$ makeinfo --ps  -o src.ps  src.texi; echo "rc=$?"   # rc=0, no src.ps
$ makeinfo --dvipdf -o src.dvi src.texi; echo "rc=$?" # rc=0, no artefact
```

### P1b. NEW, WORSE: makeinfo --pdf skips node cross-reference validation entirely

Same defective source, six formats. `--pdf` exits 0 AND writes a real PDF whose broken
reference text is baked in, with EMPTY stderr. This is the single most dangerous finding:
`test -s out.pdf` passes, the exit code passes, stderr is clean, and the document is wrong.

```
$ cat broken.texi
\input texinfo
@node Top
@top T
Intro.
@menu
* Note on flags::   No such node.
@end menu
@node A
@chapter A
Bad @ref{Nonexistent} and @pxref{Also Missing}.
@bye

$ makeinfo --html --no-split -o d.html d.texi >/dev/null 2>h.err; echo "html rc=$?"; cat h.err
html rc=1
  d.texi:10: @ref reference to nonexistent node `Nonexistent'
  d.texi:10: @pxref reference to nonexistent node `Also Missing'
$ makeinfo --pdf -o d.pdf d.texi >/dev/null 2>p.err; echo "pdf rc=$?"; wc -c p.err
pdf rc=0
  p.err: 0 bytes              # completely silent
$ stat -c%s d.pdf             # 31782  <-- a PDF exists
$ pdftotext d.pdf - | grep -c 'Also Missing\|Nonexistent'
1                             # broken ref text is inside the shipped PDF
```

Note this directly contradicts makeinfo's own --help, which claims --pdf will
"call texi2dvi to generate given output, after checking validity of TEXINFO-FILE".
Measured: it does NOT check cross-reference validity.

Format-by-format for the same source (valprobe.log): dangling @ref makes info/html/plaintext/xml/
latex all rc=1 with NO artefact, but pdf rc=0 with artefact. Structural errors (@node duplicate,
unmatched @end, unknown command) DO make --pdf exit 1. So the gap is specifically node-
cross-reference validation.

### P1c. `test -s` alone is NOT sufficient: a stale PDF survives a failed build

```
$ makeinfo --pdf -o doc.pdf good.texi; echo "pass1 rc=$? size=$(stat -c%s doc.pdf)"
pass1 rc=0 size=14993
$ makeinfo --pdf -o doc.pdf broken.texi; echo "pass2 rc=$?"     # source now has an error
pass2 rc=1  pdf_before=14993 pdf_after=14993   YES_STALE_PDF_SURVIVES
$ head -c5 doc.pdf   # %PDF-  (still a valid-looking PDF from the PREVIOUS build)
```
So an incremental build that fails leaves the previous artefact in place; `test -s` green-lights it.
Always delete the artefact first, and gate on the exit code too.

### P1d. Missing texi2dvi is silent; missing TeX engine is LOUD. Different failure modes.

```
$ PATH=<texi2dvi removed> makeinfo --pdf -o doc.pdf doc.texi; echo rc=$?
rc=0    # stderr: Can't exec "texi2dvi" ...   no artefact   -> SILENT
$ PATH=<pdflatex/latex removed, texi2dvi kept> makeinfo --pdf -o doc.pdf doc.texi; echo rc=$?
rc=1    # "...you'll need to install TeX (if you don't have it) or change your PATH or TEX
        #  environment variable... See the --help output" -> LOUSY but non-zero, and no PDF
```

Ready-to-paste replacement for the "The failure that wastes the most time" section:

```markdown
## The failure that wastes the most time: exit 0 with a wrong or missing PDF

Two distinct silent-success bugs, both measured on Fedora 45 riscv64 (texi2any 7.3):

1. **No TeX installed:** `--pdf`, `--dvi`, `--ps` and `--dvipdf` all exit 0 and write no file.
   The only trace is one stderr line, `Can't exec "texi2dvi": No such file or directory`.
   (`texi2dvi` present but the TeX engine missing is different: that exits 1 loudly.)
2. **`--pdf` skips node cross-reference validation.** `--info`, `--html`, `--plaintext`, `--xml`
   and `--latex` all exit 1 and write nothing for a dangling `@ref`/`@menu`; `--pdf` exits 0,
   writes a real PDF, prints nothing to stderr, and bakes the broken reference into the output.
   Do not treat the PDF build as a validity check: run a separate Info lint pass.

Never trust the exit status or `test -s` alone, because a failed build leaves the *previous*
artefact on disk and `test -s` still passes. Delete first, assert the exit code, then assert
content:

```sh
rm -f out.pdf
makeinfo --pdf -o out.pdf doc.texi || { echo "PDF build failed"; exit 1; }
test -s out.pdf || { echo "NO PDF PRODUCED"; exit 1; }
# cheap content assertions, poppler-utils is installed on this host:
pdfinfo out.pdf | awk '/^Pages/{exit ($2>0)?0:1}'
! pdftotext out.pdf - | grep -q 'nonexistent'            # empty index => "(Index is nonexistent)"
# and lint references in a format that actually validates them:
makeinfo -o /dev/null doc.texi 2>&1 | tee refs.log
test ! -s refs.log || { echo "broken references"; exit 1; }
```
```

---

## P2 - WRONG: empty @table/@vtable/@ftable/@multitable are NOT detected at all

The skill states an empty `@table` "is an error that some passes tolerate and others abort on"
and that anti-pattern 7 is "Blocks without any @item". Measured: texi2any 7.3 accepts them with
zero diagnostics in every format, so you cannot catch this with makeinfo.

```
$ cat c2.texi   # @table @code immediately followed by @end table
$ for f in info html xml pdf; do makeinfo ...; done
C2  empty @table   info rc=0 stderr=(empty) doc.info=309 bytes
C2h empty @table   html rc=0 stderr=(empty)
C2x empty @table   xml  rc=0 stderr=(empty)
C2p empty @table   pdf  rc=0 doc.pdf=5699 bytes
C2b empty @vtable  rc=0 stderr=(empty)
C2c empty @ftable  rc=0 stderr=(empty)
C2d empty @multitable (no @item) rc=0 stderr=(empty)
```

What IS an error (exact texts, all rc=1, no artefact, in every format including --pdf):

```
doc.texi:13: `@end' expected `table', but saw `flushleft'
doc.texi:13: unmatched `@end flushleft'
doc.texi:11: unmatched `@end table'
doc.texi:11: unmatched `@end menu'
doc.texi:7:  @node seen before @end menu          # @menu with no @end menu
doc.texi:13: @bye seen before @end table          # @table never closed
doc.texi:11: @node `Dup' previously defined
doc.texi:8:  here is the previous definition as @node
doc.texi:10: unknown command `boguscom'
doc.texi:10: misplaced {
doc.texi:10: misplaced }
doc.texi:12: warning: @bye should not appear anywhere inside @ref   # warning line
doc.texi:10: @bye seen before @ref closing brace                    # error line, rc=1
```

Ready-to-paste replacement for the two-bullet list and anti-pattern 7:

```markdown
- **Dangling cross-references** (`@ref`/`@pxref`/`@xref`/`@menu` to a node that does not exist)
  and **unbalanced block commands** are the real errors. Exact texts on texi2any 7.3:
  `@ref reference to nonexistent node \`X'`, `@menu reference to nonexistent node \`X'`,
  `@node \`X' previously defined`, `\`@end' expected \`table', but saw \`flushleft'`,
  `unmatched \`@end menu\``, `@node seen before @end menu`, `@bye seen before @end table`,
  `unknown command \`X'`, `misplaced {`. All exit 1 and write no artefact (except the
  reference errors, which `--pdf` silently tolerates - see the exit-0 section).
- **Empty `@table`/`@vtable`/`@ftable`/`@multitable` blocks produce NO diagnostic at all** in
  texi2any 7.3: every format exits 0 and writes output. They are a rendering defect, not a build
  error, so a linter or code review must catch them, never `makeinfo`.
```

---

## P3 - WRONG: node-name character restrictions. Only `,` really breaks; `:` is a warning.

Skill claims "they cannot contain `.`, `,`, `:`, `;`, `(`, `)`" and that `Top`, `Summary` are
reserved. Measured:

```
@node Node With Period.   + @ref{Node With Period.}  -> rc=0, no message, info written
@node Bad: Colon          -> rc=0, WARNING ONLY:
   doc.texi:11: warning: menu entry node name should not contain `:'
@node A;b / @node C(d)    -> rc=0, no message
@node Node, With, Commas  -> rc=1, the comma SPLIT the @node arguments:
   doc.texi:11: Next reference to nonexistent `With'
   doc.texi:11: Prev reference to nonexistent `Commas'
   doc.texi:11: warning: node `Node' not in menu
```
Reserved-name test: `@node Summary`, `@node Contents`, `@node Index`, `@node Channel Index` all
build rc=0. Only a missing `Top` produces a (non-fatal) warning:
`doc.texi: warning: document without Top node`, and a node-less file gives
`doc.texi: warning: document without nodes`. Both rc=0, artefact produced.

Ready-to-paste replacement for the node-name paragraph:

```markdown
Node-name constraints, measured on texi2any 7.3: a comma is the only character that actually
breaks the build, because `@node` splits its arguments on commas - `@node Node, With, Commas`
becomes node `Node` with bogus next/prev references and exits 1. A colon in a menu entry is a
warning (`menu entry node name should not contain \`:'`) and still exits 0. `.`, `;`, `(` and `)`
are accepted with no diagnostic at all, even though they make Info file naming and `@ref`
handling fragile, so avoid them by convention rather than because the tools complain.
`Top` is the only functionally special node name: without it you get
`warning: document without Top node` (exit 0). `Summary`, `Contents` and `Index` are conventions,
not enforced - they build fine.
```

---

## P4 - WRONG: "@menu targets must match exactly" is right, but the --no-headers claim is false

### P4a. Matching semantics (measured)

```
$ # * Note on flags:: with no such node
doc.texi:6: @menu reference to nonexistent node `Note on flags'      (error, rc=1 for --info)

$ # * a::  vs  @node A     -> CASE-SENSITIVE
doc.texi:6: @menu reference to nonexistent node `a'
doc.texi:2: warning: node `Top' lacks menu item for `A' but is above it in sectioning

$ # * A.:: vs  @node A     -> TRAILING PUNCTUATION IS KEPT, so it mismatches
doc.texi:6: @menu reference to nonexistent node `A.'

$ # * A ::  vs @node A     -> TRAILING SPACE IS STRIPPED, matches fine, rc=0, no warning
```
Sectioning-consistency warnings (rc=0, still emit output):
```
doc.texi:2:  warning: node `Top' lacks menu item for `Dup' but is above it in sectioning
doc.texi:25: warning: node `invoking' in menu in `Top' but under `Building' in sectioning
```
Also: bare menu entries (`* A::` with no wrapping `@menu`) are accepted; a stray `@end menu`
without `@menu` is an error (`unmatched \`@end menu\``).

### P4b. `--no-headers` with HTML is NOT an invalid combination

```
$ makeinfo --html --no-headers -o doc.html doc.texi; echo rc=$?
rc=0                                   # no diagnostic whatsoever
$ ls doc.html                          # index.html  A.html  Index.html   (split, into a DIRECTORY)
$ grep -c 'Menu' doc.html/index.html   # 0   <- menus and nav headers dropped, that is the real effect
```
The actual trap with `--no-headers` is on **Info** output: you get a file with no `Node:` lines
that `info` cannot navigate, and it is much smaller, yet everything exits 0.
```
$ makeinfo --no-headers -o a.info base.texi; echo "rc=$? size=$(stat -c%s a.info) Node_lines=$(grep -c 'Node:' a.info)"
rc=0 size=476 Node_lines=0
$ makeinfo            -o b.info base.texi; echo "rc=$? size=$(stat -c%s b.info) Node_lines=$(grep -c 'Node:' b.info)"
rc=0 size=1054 Node_lines=8
```
Also measured, both rc=0 with only a warning (easy to miss):
```
$ makeinfo --html --split=bogus doc.texi    # makeinfo: warning: bogus is not a valid split possibility
$ makeinfo --split=chapter -o doc.info doc.texi  # makeinfo: warning: ignoring splitting for format Info
```

Ready-to-paste replacement for the flag paragraph:

```markdown
Flags that bite, measured:

- **`--no-headers` is valid in every mode** (contrary to folklore), but it silently removes all
  `Node:` lines and menus. With `--no-split`/HTML you get a shorter page; with **Info you get a
  file `info` cannot navigate** (476 bytes, 0 `Node:` lines vs 1054 bytes, 8 nodes) and exit 0.
  Never combine `--no-headers` with Info output unless you want plain text.
- `-o NAME` for a split format creates a **directory** called `NAME`, not a file. A check like
  `test -s doc.html` fails (it is a dir) while the build succeeded. Use `--no-split` when you want
  one file.
- `--split=bogus` and `--split=chapter` with Info are **warnings, not errors** (exit 0), and the
  requested behaviour is simply dropped.
```

---

## P5 - CORRECT the package table (`info` is not in `texinfo`; add the real owners)

```
$ rpm -ql texinfo | grep ^/usr/bin
/usr/bin/makeinfo
/usr/bin/pod2texi
/usr/bin/texi2any
$ rpm -q --whatprovides /usr/bin/info
info-7.3-3.fc45.riscv64                 # NOT texinfo
$ rpm -q --whatprovides /usr/bin/texindex /usr/bin/texi2dvi /usr/bin/texi2pdf /usr/bin/pdftexi2dvi \
    /usr/share/texlive/texmf-dist/tex/texinfo/texinfo.tex
texinfo-tex-7.3-3.fc45.riscv64          # all five
$ rpm -q --whatprovides /usr/bin/pdflatex
texlive-latex-svn76924-113.fc45.noarch  # not the collection meta-package
$ dnf5 repoquery --whatprovides '*/texindex' --queryformat '%{name}-%{version}-%{release}.%{arch} %{repoid}\n'
texinfo-tex-0:7.3-3.fc45.riscv64 fedora
texinfo-tex-0:7.3-3.fc45.riscv64 fedora-riscv-koji
```

So: `texindex` really does come only from `texinfo-tex` (confirmed two ways). But the skill's
`texinfo` row wrongly lists `info`, and its install/verify line relies on a repo query that does
not work cache-only:

```
$ dnf5 -C repoquery --whatprovides '*/texindex'      # (before metadata refresh) -> EMPTY, exit 0
$ dnf5 -C repoquery -l texinfo-tex                   # -> EMPTY, exit 0
$ dnf5 -C repoquery -F ...                           # Unknown argument "-F" for command "repoquery"
```
For installed files, `rpm -q --whatprovides` is instant and needs no repo metadata; use that in
the verification step and reserve `dnf5 repoquery` for "could I install this at all".

Ready-to-paste replacement table + verify block:

```markdown
| Package | Provides |
|---|---|
| `texinfo` | `makeinfo`, `texi2any`, `pod2texi` - HTML, info, plain text, XML, DocBook, LaTeX source |
| `info` | `info`, `install-info` (separate package; NOT in `texinfo`) |
| `texinfo-tex` | `texi2dvi`, `texi2pdf`, `pdftexi2dvi`, `texindex`, and `texinfo.tex` |
| `texlive-latex` | `pdflatex` and the latex formats (pulled in by `texlive-collection-latex`) |
| `texlive-collection-latex` | meta-package: base LaTeX formats and core macros |
| `texlive-collection-latexrecommended` | meta-package: `latexmk`, recommended packages, common classes |
| `latexmk` | the `latexmk` driver itself (noarch) |
| `perl-Archive-Zip` | required for `makeinfo --epub3` (without it: rc=1, `Archive::Zip is required`) |
| `poppler-utils` | `pdftotext`, `pdfinfo` - how to assert PDF *content*, not just size |

For files already on disk, `rpm -q --whatprovides /usr/bin/texindex` is instant and offline.
`dnf5 -C repoquery --whatprovides '*/texindex'` returns **nothing** when file metadata is not
cached, and `dnf5 -C repoquery -F` is not a valid dnf5 repoquery option.
```

---

## P6 - CORRECT the texindex/@printindex claim (the failure is loud for PDF, harmless for info/HTML)

Skill claim 1: "An `@printindex` builds HTML and info fine and then fails or silently drops the
index because `texindex` is not present." Measured, with texindex hidden from PATH and everything
else present:

```
  with texindex   info rc=0 entries=3 | html rc=0 entries=6 | pdf rc=0  46609B entries=3  .cps+.fns written
  without         info rc=0 entries=3 | html rc=0 entries=6 | pdf rc=1  32154B entries=0  NO .cps/.fns
                                    stderr: "texi2dvi: texindex failed"
$ pdftotext <no-texindex pdf> | grep -c nonexistent   # 2  -> page reads "(Index is nonexistent)"
```
So: info and HTML do not need `texindex` at all (texi2any sorts them itself, index is complete).
Only the PDF path uses it, it fails **loudly with rc=1**, and it still leaves a 32 KB PDF on disk
with an empty index - so `test -s` passes. The `.cps` file is a precise, cheap assertion.

Also: `@printindex cp` when the document has zero `@cindex` entries exits 0 for every format,
writes no `.cps`, and the PDF prints "(Index is nonexistent)". The skill's own minimal example
hits exactly this - it has `@printindex cp` but no `@cindex` anywhere:

```
$ makeinfo --pdf -o manual.pdf manual.texi; echo rc=$?; pdftotext -f <index page> manual.pdf -
rc=0   # 5 pages, "Output written on manual.pdf (5 pages, 72107 bytes)"
Concept Index
(Index is nonexistent)
$ ls manual.cps   # No such file or directory
$ grep -c cindex manual.texi   # 0
```

Ready-to-paste replacement for trap 1 and the "If @printindex produces nothing" line:

```markdown
1. **`texindex` comes from `texinfo-tex`, not `texinfo`** (confirmed with `rpm -q --whatprovides`).
   It is needed only for the *printed* index, i.e. DVI/PDF. HTML and info index output is complete
   without it. When it is missing, `makeinfo --pdf` exits **1** with
   `texi2dvi: texindex failed` - but it still leaves a full-size PDF whose index page reads
   `(Index is nonexistent)`. Assert `test -s doc.cps` for each index you declare.
2. An `@printindex cp` with no matching `@cindex` entries is accepted silently (exit 0, no `.cps`
   file, empty index page in the PDF). If your example or template has `@printindex`, it needs at
   least one `@cindex`/`@findex`, otherwise the index is dead weight in every output.
```

---

## P7 - LaTeX: pdflatex/latexmk measured behaviour, several wording corrections

### P7a. `-interaction` and the "hangs on error" claim: the mechanism is a terminal, not "no terminal"

```
$ timeout 30 pdflatex bad.tex < /dev/null; echo rc=$?          # 153 ms
rc=1                       # did NOT hang; TeX sees a non-tty stdin and bails
$ timeout 30 pdflatex -interaction=errorstopmode bad.tex < /dev/null
rc=1                       # still no hang
$ python pty.fork() [real tty], plain `pdflatex bad.tex`
BLOCKED_WAITING_FOR_INPUT after 8.2s, pty tail ends: "l.4 \undefinedmacro  {x}  ? "
$ latexmk -pdf bad.tex                 (real tty)  -> BLOCKED_ON_PROMPT after 10.4s
$ latexmk -pdf -interaction=nonstopmode bad.tex (real tty) -> finished in 0.4s
$ latexmk -pdf -verbose doc.tex | grep Running
Running 'pdflatex  -recorder  "doc.tex"'      # latexmk injects NO -interaction flag
```
So the skill's sentence "In a script, CI job, or agent shell with no terminal attached, that looks
exactly like a hang" is **inverted**: with no terminal, TeX exits 1 quickly. The hang happens in an
*interactive* terminal (including a pty), and `latexmk` does not protect you there because it adds
no interaction flag of its own.

### P7b. Exit codes vs artefacts for the erroring doc (`\undefinedmacro`)

```
pdflatex (default interaction, non-tty stdin)   rc=1  pdf=NONE
pdflatex -interaction=nonstopmode               rc=1  pdf=13475   <-- rc!=0 but a PDF exists, "Before." and "After." both present
pdflatex -interaction=nonstopmode -halt-on-error rc=1 pdf=NONE
   log: "!  ==> Fatal error occurred, no output PDF file produced!"
latexmk -pdf -interaction=nonstopmode            rc=12 pdf=13475  "Latexmk: Errors, so I did not complete making targets"
latexmk -pdf -interaction=nonstopmode -halt-on-error rc=12 pdf=NONE
```
latexmk's failure code is **12**, and nonstopmode produces a partial PDF anyway.

### P7c. Undefined references: single pass vs latexmk pass count (skill claim CONFIRMED, now measured)

```
$ pdflatex -interaction=nonstopmode doc.tex     # single pass, doc has refs + \bibliography
rc=0   # exit 0 (!) while the PDF has 7 "??"
   LaTeX Warning: Reference `sec:results' on page 1 undefined
   LaTeX Warning: There were undefined references.
   LaTeX Warning: Label(s) may have changed. Rerun to get cross-references right.

$ latexmk -C doc.tex; latexmk -pdf -interaction=nonstopmode doc.tex
latexmk rc=0   ??=2   pdflatex x3, makeindex x1, bibtex x2  (6 rule runs)
   Run number 1 of rule 'pdflatex'
   Run number 1 of rule 'makeindex doc.idx'
   Run number 1 of rule 'bibtex doc'
   Run number 2 of rule 'pdflatex'
   Run number 2 of rule 'bibtex doc'
   Run number 3 of rule 'pdflatex'
   Latexmk: All targets (doc.pdf) are up-to-date
```
latexmk resolved every legitimate reference (Section 2, Table 1, Equation (1) all correct); the 2
residual `??` are the labels that genuinely do not exist (`fig:none`, `app:missing`) plus a missing
bib entry, which no pass count can fix. Manual `bibtex` + 3 passes reached the same state.

Ready-to-paste replacement for the LaTeX discipline section:

```markdown
### What actually happens, measured (TeX Live 2026, latexmk 4.88)

- LaTeX's default interaction stops at an error and waits for keyboard input **only when stdin is
  a terminal**. With redirected stdin (script, CI, agent shell) it exits 1 immediately. So the hang
  risk is at an interactive prompt, and `latexmk` does not protect you: its default command line is
  `pdflatex -recorder file.tex`, with no `-interaction` flag. Pass `-interaction=nonstopmode`
  explicitly even to `latexmk`.
- Exit codes are not a success signal on their own:
  - `pdflatex -interaction=nonstopmode` on a fatal error: **rc=1 and still writes a partial PDF**.
  - `pdflatex ... -halt-on-error`: **rc=1 and no PDF** ("Fatal error occurred, no output PDF file
    produced!"). Prefer this in CI.
  - `latexmk` on error: **rc=12**, and without `-halt-on-error` it leaves a partial PDF behind.
- A single-pass `pdflatex` exits **0** while the PDF contains `??` for every unresolved reference,
  and warns `Rerun to get cross-references right`. `latexmk -pdf` on a document with a TOC,
  `bibtex` and `makeindex` chose 6 runs (pdflatex x3, makeindex x1, bibtex x2) and resolved
  everything that had a real label.
- Assert the artefact, then grep the log; `??` count via `pdftotext` is the strongest check:
  `pdftotext doc.pdf - | grep -c '??'` must be 0.
```

---

## P8 - `listings` has NO Rust language here. Directly relevant to this workspace.

```
$ pdflatex -interaction=nonstopmode -halt-on-error (lstset{language=Rust})
! Package Listings Error: Couldn't load requested language.
! Package Listings Error: language rust undefined.
   language=Rust  rc=1   language=rust rc=1   language=RUST rc=1
   language=C++/Python/bash/Bash/Java/make/tcl/XML  rc=0
$ ls /usr/share/texlive/texmf-dist/tex/latex/listings/
listings.cfg listings.sty lstlang1.sty lstlang2.sty lstlang3.sty lstdoc.sty ...
listings-riscv.prf listings-python.prf listings-bash.prf listings-lua.prf ...   # no rust profile
```
Any Rust documentation written with `listings` on this host must either define the language itself
(`\lstdefinelanguage{Rust}{...}`) or use `fancyvrb`. This single error is what made latexmk stop
after run 1 and ship a PDF full of `??` during these probes, so it is a real, reachable trap here.
(There is also a `listings-riscv.prf` profile available, useful for this hardware's manuals.)

---

## P9 - kpsewhich inventory (present vs missing). Nothing was installed.

```
PRESENT (26): hyperref  fancyhdr  booktabs  microtype  xcolor  tikz(+pgf)  listings  longtable
  titlesec  enumitem  amsmath  geometry  index  multicol  fancyvrb  ragged2e  caption  subcaption
  siunitx  environ  trimspaces  xparse  expl3  bookmark  nameref  varioref
MISSING (7): cleveref  upquote  framed  tcolorbox  mdframed  needspace  ltablex
$ kpsewhich listing.sty   # EMPTY - the package is `listings`, there is no listing.sty
$ dnf5 repoquery --whatprovides '*/cleveref.sty'
texlive-cleveref-svn77682-7.fc45.noarch        # available, just not installed
   upquote -> texlive-upquote | framed -> texlive-framed | tcolorbox -> texlive-tcolorbox
   mdframed / needspace / ltablex -> no provider found
```
Correction to note in the skill: the probe name `listing` does not exist (`kpsewhich listing.sty`
is empty) - the package is `listings`. And `cleveref` is a very common documentation dependency
that is NOT in `collection-latex`/`collection-latexrecommended` here, so `\cref` will fail until
`texlive-cleveref` is installed.

---

## P10 - Formats that genuinely work, and `man` does not exist

Full matrix with **TeX absent** (`rpm -q texinfo-tex` -> not installed):

```
info              rc=0  src.info  1063B
html (split)      rc=0  src_html/ index.html Building.html Invoking.html Concept-Index.html
html --no-split   rc=0  src.html  6660B
plaintext         rc=0  src.txt   476B
xml               rc=0  src.xml   2923B
docbook           rc=0  src.xml   1092B
latex             rc=0  src.tex   4170B     <-- works without TeX; not in the skill's list
epub3             rc=1  "makeinfo: Archive::Zip is required for EPUB file output"
pdf / dvi / ps / dvipdf  rc=0  NO ARTEFACT (the trap)
```
With TeX present, pdf/dvi/ps all succeed (`--pdf` 43040B, `--dvi` 3108B, `--ps` 128993B). The
**first** PDF build on this box spends real time generating bitmap fonts:
```
kpathsea: Running mktexpk --mfmode / --bdpi 600 ... input cmbx12
mktexpk: .../cmbx12.864pk: successfully generated.
```
(13.6 KB of stderr, ~2x slower than later builds; cached under `~/.texlive2026/texmf-var/fonts/pk`.)

**There is no man output format in texi2any 7.3.** Probed directly:
```
$ makeinfo --help | grep -i man          # nothing
$ texi2any --man / --format=man / --output-format=man
rc=1  Unknown option: man | Unknown option: format | Unknown option: output-format
$ ls /usr/share/texi2any/Texinfo/Convert/
Info.pm HTML.pm DocBook.pm LaTeX.pm Plaintext.pm TexinfoMarkup.pm IXIN.pm ...  # no Man.pm
```
To get a man page from a `.texi` you must go through plaintext/`pod2man`/hand-written roff. On this
host `pod2man` exists, `help2man`, `pandoc` and `mdbook` do not:
```
$ command -v pod2man help2man pandoc mdbook
/usr/bin/pod2man          # the others empty - skill's pandoc/mdbook claims still hold
```

---

## P11 - Makeinfo's own diagnostics are not all "warnings": the grep recipe under-reports

The skill's recipe `makeinfo doc.texi 2>&1 | grep -c warning` reports **1** on a document with
three errors and one warning, because most texi2any diagnostics do not contain the word
"warning":
```
$ makeinfo --no-split -o /dev/null d.texi 2>&1 | grep -c warning    # 1
$ makeinfo --no-split -o /dev/null d.texi 2>&1 | grep -c .          # 4
  d.texi:10: @ref reference to nonexistent node `Nonexistent'
  d.texi:10: @pxref reference to nonexistent node `Also Missing'
  d.texi:2: warning: node `Top' lacks menu item for `A' but is above it in sectioning
  d.texi:6: @menu reference to nonexistent node `Note on flags'
```
Also: `makeinfo doc.texi` with no `-o` **writes an output file** as a side effect of linting
(`makeinfo doc.texi; rc=0` left a 306-byte `doc.info` in the source directory); add `-o /dev/null`
for a pure lint pass. With `--no-headers` and no `-o`, Info goes to stdout instead (28 bytes, no
file written), matching the documented behaviour. `--no-warn` hides only the `warning:`-prefixed
lines (rc stays 1), so it is not a way to make a build pass.

Ready-to-paste replacement:

```markdown
Lint with a format that validates references, into a sink so no artefact is written, and treat any
output as failure - most texi2any diagnostics do not contain the word "warning":

```sh
makeinfo -o /dev/null doc.texi 2>&1 | tee build.log
test ! -s build.log || { echo "makeinfo diagnostics:"; cat build.log; exit 1; }
```
`grep -c warning` under-counts: a document with three errors and one warning scores 1.
```

---

## P12 - Environment facts worth recording for this host

- The riscv64 `texlive-collection-*` install profile is exactly what the coordinator reported:
  long rpm unpack/scriptlet phase, high CPU, no network. In this session `texi2dvi`, `texindex`,
  `pdflatex` and `latexmk` all appeared within ~5 minutes of the transaction already being well
  underway, with `rpm -qa | wc -l` (3141 packages) moving late. Waiting was correct; nothing was
  wrong with the transaction. `rpm -qa | wc -l` is a cheap "still working" signal that does not
  disturb it.
- Do not use `dnf5 -C repoquery` to answer "which package owns this file" unless file metadata is
  cached; it silently returns nothing. `rpm -q --whatprovides` is offline, instant, and reliable.
- `kpsewhich` is fast here (~1 s for 30 lookups), so "is this macro package actually installed"
  should always be checked rather than assumed.
- poppler-utils is installed: prefer `pdfinfo`/`pdftotext` assertions over `test -s` for PDFs.

## Claims I could NOT verify, and why

1. The install one-liner's resilience switches (`retries=400`, `timeout=120`,
   `max_parallel_downloads=3`) and the `All mirrors were tried` failure mode: I was instructed not
   to run a competing transaction, so the switches were never exercised by me. I only observed one
   transaction complete.
2. `texlive-collection-latex` / `-latexrecommended` as the *source* of specific binaries: I could
   confirm real owners with `rpm -q --whatprovides` (e.g. `pdflatex` -> `texlive-latex`), but I did
   not walk the meta-package dependency trees, so "collection-latexrecommended gives latexmk" is
   confirmed only in the weak sense that both are installed.
3. Whether upstream texi2any intends `--pdf` to skip cross-reference validation (a bug or by
   design): I measured the behaviour, not the intent. Worth filing upstream, but unverified here.
4. `mdframed`, `needspace`, `ltablex` have no repo provider found on this box; I did not check
   whether those names exist under different Fedora subpackage naming, only `*/NAME.sty`.
5. Anything involving a TeX Live version other than 2026: only one release is installed here.
