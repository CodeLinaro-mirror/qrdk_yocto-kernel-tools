#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
#
# Hermetic tests for the tools' exit codes and output streams: scc, spp,
# kconf.cmd, kgit, kgit-meta, symbol_why.py and kconf_check. Results go to
# stdout, diagnostics to stderr, and every error path exits non-zero.
#
# Each case runs in a fresh copy of the fixtures in a temp dir. Needs
# bash, git and python3; no kernel tree or compiler.
#
# Exit 0 only if every check passes.
set -u

here=$(dirname "$(readlink -f "$0")")
# KT_TOOLS: test another tools dir (e.g. an older checkout)
tools=$(readlink -f "${KT_TOOLS:-$here/../../../tools}")
PATH=$tools:$PATH
export PATH

# keep git hermetic: no user config, fixed identity
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=selftest GIT_AUTHOR_EMAIL=selftest@example.com
export GIT_COMMITTER_NAME=selftest GIT_COMMITTER_EMAIL=selftest@example.com

top=$(mktemp -d)
trap 'chmod -R u+w "$top" 2>/dev/null; rm -rf "$top"' EXIT

fails=0
checks=0
case_name=""

# case <name> <fixture dir>: start a case in a fresh copy of the fixture
case_start() {
    case_name=$1
    work=$top/$1
    mkdir -p "$work"
    if [ -n "$2" ]; then
        cp -r "$here/$2/." "$work/"
    fi
    out=$top/$1.out
    err=$top/$1.err
    cd "$work" || exit 1
}

# run <cmd...>: run in the case dir, keep stdout/stderr/rc
run() {
    "$@" >"$out" 2>"$err"
    rc=$?
}

fail() {
    fails=$((fails+1))
    echo "  FAIL [$case_name]: $*"
}

check() {
    checks=$((checks+1))
}

expect_rc() {
    check
    [ "$rc" -eq "$1" ] || fail "exit code $rc, expected $1"
}

expect_out_empty() {
    check
    [ ! -s "$out" ] || fail "stdout not empty: $(head -n 3 "$out")"
}

expect_err_empty() {
    check
    [ ! -s "$err" ] || fail "stderr not empty: $(head -n 3 "$err")"
}

expect_out_has() {
    check
    grep -q -e "$1" "$out" || fail "stdout lacks '$1'"
}

expect_err_has() {
    check
    grep -q -e "$1" "$err" || fail "stderr lacks '$1'"
}

expect_err_lacks() {
    check
    ! grep -q -e "$1" "$err" || fail "stderr has '$1'"
}

expect_file_has() {
    check
    grep -q -e "$2" "$1" 2>/dev/null || fail "$1 lacks '$2'"
}

expect_count() {
    check
    n=$(grep -c -e "$2" "$1" 2>/dev/null)
    [ "$n" = "$3" ] || fail "$1 has ${n:-0} '$2' lines, expected $3"
}

expect_no_file() {
    check
    [ ! -e "$1" ] || fail "$1 exists"
}

# ---- scc --------------------------------------------------------------------
case_start scc-noargs scc
run scc
expect_rc 1; expect_out_empty; expect_err_has "scc \[--help\]"

case_start scc-configs-noqueue scc
mkdir o; run scc --configs -o o
expect_rc 1; expect_out_empty
expect_err_has "\[ERROR\]: no configuration queue found"
expect_err_lacks "scc \[--help\]"

case_start scc-good scc
mkdir o; run scc -o o good.scc
expect_rc 0; expect_out_empty; expect_err_empty
expect_file_has o/config.queue "foo.cfg # hardware"
expect_file_has o/meta-series "kconf .*/foo.cfg # hardware"

case_start scc-good-v scc
mkdir o; run scc -v -o o good.scc
expect_rc 0; expect_out_empty; expect_err_has "\[INFO\]"

case_start scc-good-stdout scc
run scc good.scc
expect_rc 0; expect_out_has "kconf .*/foo.cfg # hardware"

case_start scc-configs scc
mkdir o; scc -o o good.scc >/dev/null 2>&1
run scc --configs -o o
expect_rc 0; expect_out_has "configs/.*foo.cfg"; expect_err_empty

case_start scc-bad scc
mkdir o; run scc -o o bad.scc
expect_rc 1; expect_out_empty
expect_err_has "\[ERROR\]: processing of file .* failed"
expect_err_has "not_a_command: "
expect_err_has "Context around the error is:"

case_start scc-bad-deep scc
mkdir o; run scc -o o bad-deep.scc
expect_rc 1; expect_out_empty
expect_err_has "Context around the error is:"
expect_err_has "not_a_command arg"

case_start scc-fixup scc
mkdir o; run scc -DMODULE_OR_Y=m -o o fix.scc
expect_rc 0; expect_out_empty
expect_file_has o/fixups "CONFIG_BAR=m"
expect_err_lacks "\[DEBUG\]"

case_start scc-fixup-v scc
mkdir o; run scc -v -DMODULE_OR_Y=m -o o fix.scc
expect_rc 0; expect_err_has "\[DEBUG\]: override:"

case_start scc-as-module scc
mkdir o; run scc -o o mod.scc
expect_rc 0; expect_out_empty; expect_err_empty
expect_file_has o/configs/module-override-bar.cfg "^CONFIG_BAR=m"
expect_file_has o/configs/bar.cfg "^CONFIG_BAR=y"
expect_count o/config.queue "/bar.cfg # hardware" 1
expect_count o/config.queue "/module-override-bar.cfg # hardware" 1

case_start scc-kconf-missing scc
mkdir o; run scc -o o kconf-missing.scc
expect_rc 1; expect_out_empty
expect_err_has "could not find kconf nope.cfg"

# -w: warn, still queue the fragment, and the merge reports it
case_start scc-kconf-missing-w scc
mkdir o; run scc -w -o o kconf-missing.scc
expect_rc 0; expect_out_empty
expect_err_has "WARNING: could not find kconf nope.cfg"
expect_err_has "\[ERROR\]: kconf fragment nope.cfg not found"
expect_err_lacks "cannot stat"
expect_file_has o/config.queue "nope.cfg # hardware"
cfgs=$(scc --configs -o o)
run merge_config.sh -m -O o $cfgs
expect_rc 1; expect_err_has "nope.cfg' does not exist"

# ---- spp --------------------------------------------------------------------
case_start spp-noargs spp
run spp
expect_rc 1; expect_out_empty; expect_err_has "spp \[--help\]"

case_start spp-nofile spp
run spp -o pp missing.scc
expect_rc 1; expect_out_empty

case_start spp-good-stdout spp
run spp -I. good.scc
expect_rc 0; expect_out_has "kconf hardware .*cfg/foo.cfg"; expect_err_empty

case_start spp-good-out spp
run spp -I. -o pp good.scc
expect_rc 0; expect_out_empty; expect_err_empty
expect_file_has pp "kconf hardware .*cfg/foo.cfg"

case_start spp-good-v spp
run spp -v -I. -o pp good.scc
expect_rc 0; expect_out_empty; expect_err_has "\[INFO\]"
check; grep -q "\[INFO\]" pp && fail "[INFO] written to the output file"

for c in inc-missing:"could not find file cfg/nope.scc" \
         inc-cfg-missing:"could not find config fragment: nope.cfg" \
         inc-patch-missing:"could not find patch: nope.patch" \
         inc-defconfig-missing:"could not find defconfig: nope_defconfig" \
         kconf-missing:"could not find kconf nope.cfg"; do
    f=${c%%:*}; msg=${c#*:}
    case_start spp-$f spp
    run spp -I. -o pp $f.scc
    expect_rc 1; expect_out_empty; expect_err_has "$msg"
    expect_err_lacks "readlink"
    expect_no_file pp
done

case_start spp-inc-cfg-missing-i spp
run spp -i -I. -o pp inc-cfg-missing.scc
expect_rc 1; check; [ -e pp ] || fail "-i did not keep the partial output"

case_start spp-inc-defconfig spp
run spp -I. -o pp inc-defconfig.scc
expect_rc 0; expect_err_empty
expect_file_has pp "test_defconfig"

case_start spp-kconf-missing-w spp
run spp -w -I. -o pp kconf-missing.scc
expect_rc 0; expect_out_empty
expect_err_has "WARNING: could not find kconf nope.cfg"
expect_file_has pp "kconf hardware nope.cfg"

case_start spp-find-bsp spp
run spp -I. --find -DKMACHINE=qemutest -DKTYPE=standard
expect_rc 0; expect_out_has "bsp/qemutest/qemutest-standard.scc"; expect_err_empty

case_start spp-find-bsp-v spp
run spp -v -I. --find -DKMACHINE=qemutest -DKTYPE=standard
expect_rc 0; expect_out_has "bsp/qemutest/qemutest-standard.scc"
expect_err_has "^checking .*qemutest-standard.scc"
check; [ "$(wc -l <"$out")" -eq 1 ] || fail "--find -v stdout is not just the BSP file"

# no match is "use defconfig" for the bbclass: rc 1, silent
case_start spp-find-none spp
run spp -I. --find -DKMACHINE=nomachine -DKTYPE=standard
expect_rc 1; expect_out_empty; expect_err_empty

case_start spp-find-noargs spp
run spp --find
expect_rc 1; expect_out_empty
expect_err_has "\[ERROR\]: No files provided"

# ---- kgit -------------------------------------------------------------------
case_start kgit-noargs ""
run kgit
expect_rc 1; expect_out_empty; expect_err_has "Available commands"

case_start kgit-help ""
run kgit -h
expect_rc 0; expect_out_has "kgit -h"; expect_err_empty

case_start kgit-meta-default ""
git init -q
run kgit --meta
expect_rc 0; expect_out_has "^.kernel-meta$"
expect_file_has .metadir "^.kernel-meta$"
check; [ -d .kernel-meta/cfg/scratch ] || fail "meta dir not created"

case_start kgit-meta-found ""
git init -q; mkdir -p mymeta/cfg; touch mymeta/cfg/x
run kgit --meta
expect_rc 0; expect_out_has "^mymeta$"

# a read-only dir can't hold the meta dir (root can write anyway, skip)
if [ "$(id -u)" -ne 0 ]; then
    case_start kgit-meta-readonly ""
    git init -q; chmod 555 .
    run kgit --meta
    chmod 755 .
    expect_rc 1; expect_out_empty
    expect_err_has "\[ERROR\]: could not create meta directory"
fi

# ---- kgit-meta --------------------------------------------------------------
# kgit_repo: a repo on master with one commit
kgit_repo() {
    git init -q -b master
    echo base > f; git add f; git commit -q -m base
}

case_start kgit-meta-noargs ""
run kgit-meta
expect_rc 1; expect_out_empty; expect_err_has "kgit-meta \["

case_start kgit-meta-noseries ""
run kgit-meta nope
expect_rc 1; expect_out_empty; expect_err_has "meta series 'nope' does not exist"

case_start kgit-meta-good ""
kgit_repo
printf 'branch: a\nbranch: master\nmerge: a\nbranch: a\n' > ../good.series
run kgit-meta ../good.series
expect_rc 0; expect_out_has "\[INFO\]: branch merge: a"
check; [ "$(git branch --show-current)" = a ] || fail "not on branch a"

case_start kgit-meta-badbranch ""
kgit_repo; git branch a
printf 'branch: bad..name\nmerge: a\n' > ../bad.series
run kgit-meta ../bad.series
expect_rc 1; expect_err_has "\[ERROR\]: create of branch bad..name failed"
check; grep -q "branch merge" "$out" && fail "carried on to the merge"

case_start kgit-meta-conflict ""
kgit_repo
git checkout -q -b c1; echo c1 > f; git commit -q -a -m c1
git checkout -q master; echo m > f; git commit -q -a -m m
printf 'branch: c1\nbranch: master\nmerge: c1\n' > ../conflict.series
run kgit-meta ../conflict.series
expect_rc 1; expect_err_has "\[ERROR\]: merge of branch c1 failed"

case_start kgit-meta-nomergebranch ""
kgit_repo
printf 'merge: nobranch\n' > ../nomerge.series
run kgit-meta ../nomerge.series
expect_rc 1; expect_err_has "branch nobranch does not exist"

# ---- symbol_why.py ----------------------------------------------------------
# sw_meta [queue line...]: a .kernel-meta with frag.cfg queued (or the
# given queue lines)
sw_meta() {
    mkdir -p .kernel-meta/configs
    cp frag.cfg .kernel-meta/configs/
    if [ $# -eq 0 ]; then
        set -- "configs/frag.cfg # hardware"
    fi
    printf '%s\n' "$@" > .kernel-meta/config.queue
}

# sw <args...>: symbol_why.py with the environment kernel-yocto.bbclass sets
sw() {
    run env ARCH=x86 SRCARCH=x86 CC=gcc LD=ld KERNELVERSION=1.0 \
        symbol_why.py --dotconfig=dot-config --ksrc=. "$@"
}

case_start sw-blame symbol_why
sw_meta; sw --blame ""
expect_rc 0; expect_err_empty; expect_out_has "CONFIG_FOO : y"

case_start sw-mismatch symbol_why
sw_meta; sw --mismatches ""
expect_rc 0; expect_err_empty
expect_out_has "'CONFIG_BAR' last val (y) and .config val (n) do not match"

# -v diagnostics go to stderr, the analysis stays on stdout
case_start sw-blame-v symbol_why
sw_meta; sw -v --blame FOO
expect_rc 0; expect_out_has "symbol blame for FOO"
expect_err_has "\[INFO\]: dotconfig: dot-config"
check; grep -q "\[INFO\]: dotconfig" "$out" && fail "-v diagnostics on stdout"

# no progress dots in a single-symbol --extended analysis
case_start sw-extended-sym symbol_why
sw_meta; sw --summary --extended --sanity FOO
expect_rc 0; expect_out_has "option 'FOO' summary"
check; grep -q "^\. " "$out" && fail "progress dots on stdout"

case_start sw-selftest symbol_why
run env ARCH=x86 CC=gcc LD=ld symbol_why.py --selftest --ksrc=.
expect_rc 0; expect_out_has "Kconfig parsed successfully"

for c in "sw-unknown-sym:config 'NOPE' not found in the configuration:--blame NOPE" \
         "sw-nodotconfig:.config 'nope.config' does not exist:--dotconfig=nope.config --blame x"; do
    name=${c%%:*}; rest=${c#*:}; msg=${rest%%:*}; a=${rest#*:}
    case_start $name symbol_why
    sw_meta; sw $a
    expect_rc 1; expect_out_empty
    expect_err_has "\[ERROR\]: $msg"; expect_err_lacks "Traceback"
done

case_start sw-noarch symbol_why
sw_meta; run env -u ARCH -u SRCARCH symbol_why.py --dotconfig=dot-config --ksrc=. --blame ""
expect_rc 1; expect_out_empty; expect_err_has "\[ERROR\]: source arch must be set"

case_start sw-missing-frag symbol_why
sw_meta "configs/gone.cfg # hardware"; sw --blame ""
expect_rc 1; expect_out_empty
expect_err_has "\[ERROR\]: .kernel-meta/configs/gone.cfg: No such file"
expect_err_lacks "Traceback"

case_start sw-bad-queue symbol_why
sw_meta "configs/frag.cfg"; sw --blame ""
expect_rc 1; expect_out_empty
expect_err_has "config.queue:1: expected '<fragment> # <type>'"
expect_err_lacks "Traceback"

case_start sw-kconfig-parse symbol_why
sw_meta; printf 'config X\n\tdepends on (\n' >> Kconfig; sw --blame ""
expect_rc 1; expect_out_empty
expect_err_has "\[ERROR\]: could not parse the kernel Kconfig: .*Kconfig:[0-9]*: error"
expect_err_lacks "Traceback"

# ---- kconf_check ------------------------------------------------------------
case_start kconf_check-noargs kconf_check
run kconf_check
expect_rc 1; expect_out_empty; expect_err_has "kconf_check \[--help\]"

case_start kconf_check-nodotconfig kconf_check
run kconf_check -o art --report nope.config . frag.cfg
expect_rc 1; expect_out_empty; expect_err_has "Could not find .config"

case_start kconf_check-nosource kconf_check
run kconf_check -o art --report dot-config /nonexistent frag.cfg
expect_rc 1; expect_out_empty; expect_err_has "Could not find kernel source"

case_start kconf_check-report kconf_check
run kconf_check -o art --report dot-config . frag.cfg
expect_rc 0; expect_err_empty
expect_out_has "^\[invalid (1)\]"
expect_out_has "^\[mismatch (2)\]"
cp "$out" report.plain

# -v adds progress on stderr only, the report is unchanged
case_start kconf_check-report-v kconf_check
run kconf_check -v -o art --report dot-config . frag.cfg
expect_rc 0; expect_err_has "\[INFO\]"
check; cmp -s "$out" "$top/kconf_check-report/report.plain" ||
    fail "-v changed the report on stdout"

case_start kconf_check-missing-frag kconf_check
run kconf_check -o art --report dot-config . frag.cfg gone.cfg
expect_rc 1; expect_out_empty
expect_err_has "\[ERROR\]: kconf_check: merge_config.sh failed"

echo "      $checks checks, $fails failed"
[ $fails -eq 0 ]
