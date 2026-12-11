#!/bin/sh
# Exercise bench-scenes.sh: a synthetic run log goes through the real profile-harness.sh --analyze,
# and --rows must turn its report into the expected Markdown row (so a change to the report's
# format breaks this test instead of blanking the table). Also checks the argument guards.
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/../../.." && pwd)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/macbox-bench-scenes.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
fail() { echo "bench-scenes: $*" >&2; exit 1; }
bench="$root/tools/macos/bench-scenes.sh"

run="$tmp/lbl-scene-1"
mkdir -p "$run"
printf 'git_head=abc1234\n' > "$run/meta.txt"
i=0
while [ "$i" -lt 6 ]; do
    echo "INFO gdk_gpu::metal: metal frame summary frame=$((i * 100)) fps=22.00 frame_ms=45.0 p50_ms=44.0 p95_ms=53.0 p99_ms=61.0 max_ms=200.0 over_100ms=1 gpu_ms=44.0 upload_ms=2.0 present_ms=0.2 gpu_errors=0"
    echo "macbox_metal: gpu_ms/frame (n=99 5.0s): cb=42.00 mfx=0.45 comp(title=17.00 clamp=0.10 mix=10.00 aux=0.05) rend(vtx=6.00 frag=8.00 depth=3.00 color=12.00) blit(sdepth=0.20 other=0.30) enc_sum=43.00"
    echo "macbox_metal: stats/frame (n=99 5.0s): cbs=20.0 enc(c=90.0 r=170.0 b=50.0) disp=1500.0 draw=200.0 mesh=1200.0 ind(c=0.0/1400.0/u1=1400.0 r=49.0/9000.0) bar(c=600.0+0.0/n=100.0/r=480.0/s=20.0 r=3.0) sdepth=47.0"
    i=$((i + 1))
done > "$run/run.log"
echo "macbox_metal: command buffer 7 failed: code 3, Caused GPU Address Fault Error" >> "$run/run.log"

sh "$root/tools/macos/profile-harness.sh" --analyze "$run" > /dev/null
[ -f "$run/report.md" ] || fail "profile-harness.sh wrote no report.md"

got=$(sh "$bench" --rows "$run" | tail -n 1)
want='| lbl-scene-1 | abc1234 | 22.00 | 22.00 | 53.0 | 61.0 | 200.0 | 4 | 42.00 | 600.0 | 1400 | 1 |'
[ "$got" = "$want" ] || fail "row from the harness report: got '$got', want '$want'"

# A run without frames still gets a row, marked as such.
empty="$tmp/lbl-empty-1"
mkdir -p "$empty"
printf 'git_head=abc1234\n' > "$empty/report.md"
: > "$empty/run.log"
case "$(sh "$bench" --rows "$empty" | tail -n 1)" in
    "| lbl-empty-1 | abc1234 | no frames |"*) ;;
    *) fail "a run without frames is not marked 'no frames'" ;;
esac

# A collision in a later run must be detected before restoring any saves,
# running the harness, or overwriting earlier results. Use a fake harness so
# the test never starts a title or alters a real profile.
fake="$tmp/fake-source"
mkdir -p "$fake/tools/macos" "$tmp/collision-scenes/a/data.clean/title" "$tmp/collision-scenes/b/data.clean/title"
: > "$fake/.macbox-root"
cp "$bench" "$fake/tools/macos/bench-scenes.sh"
cat > "$fake/tools/macos/profile-harness.sh" <<'EOF'
#!/bin/sh
echo called > "$TEST_HARNESS_CALLED"
EOF
for kind in run console report rows; do
    data="$tmp/collision-data-$kind"; out="$tmp/collision-out-$kind"
    mkdir -p "$data/title" "$out"
    printf 'original\n' > "$data/title/save"
    printf 'replacement\n' > "$tmp/collision-scenes/a/data.clean/title/save"
    case "$kind" in
        run) mkdir -p "$out/lbl-b-1"; sentinel="$out/lbl-b-1/keep" ;;
        console) sentinel="$out/lbl-b-1.console.log" ;;
        report) sentinel="$out/lbl.md" ;;
        rows) sentinel="$out/.lbl.rows" ;;
    esac
    printf 'previous\n' > "$sentinel"
    called="$tmp/called-$kind"
    if TEST_HARNESS_CALLED="$called" sh "$fake/tools/macos/bench-scenes.sh" --scenes "$tmp/collision-scenes" --data-dir "$data" --out "$out" --label lbl --runs 1 -- t.exe > /dev/null 2> "$tmp/err"; then
        fail "accepted existing $kind output"
    fi
    [ "$(cat "$data/title/save")" = original ] || fail "changed data before rejecting $kind collision"
    [ "$(cat "$sentinel")" = previous ] || fail "overwrote existing $kind output"
    [ ! -e "$called" ] || fail "started a harness before rejecting $kind collision"
    [ ! -e "$out/lbl-a-1" ] || fail "started an earlier run before rejecting $kind collision"
done

# Restoring a scene over itself must fail before deleting the source.
overlap="$tmp/overlap"
mkdir -p "$overlap/scenes/a/data.clean/title"
printf 'source\n' > "$overlap/scenes/a/data.clean/title/save"
for data in "$overlap/scenes/a/data.clean" "$overlap"; do
    if TEST_HARNESS_CALLED="$tmp/overlap-called" sh "$fake/tools/macos/bench-scenes.sh" --scenes "$overlap/scenes" --data-dir "$data" --out "$tmp/overlap-out" --label overlap --runs 1 -- t.exe > /dev/null 2> "$tmp/err"; then
        fail "accepted overlapping scene and data directories"
    fi
    [ "$(cat "$overlap/scenes/a/data.clean/title/save")" = source ] || fail "altered the source save"
    [ ! -e "$tmp/overlap-called" ] || fail "started a harness with overlapping directories"
done

data="$tmp/output-overlap-data"
mkdir -p "$data/title"
printf 'original\n' > "$data/title/save"
for out in "$data/results" "$tmp/collision-scenes/results"; do
    if TEST_HARNESS_CALLED="$tmp/output-overlap-called" sh "$fake/tools/macos/bench-scenes.sh" --scenes "$tmp/collision-scenes" --data-dir "$data" --out "$out" --label overlap --runs 1 -- t.exe > /dev/null 2> "$tmp/err"; then
        fail "accepted output inside scene or data directories"
    fi
    [ "$(cat "$data/title/save")" = original ] || fail "altered data before rejecting overlapping output"
    [ ! -e "$tmp/output-overlap-called" ] || fail "started a harness with overlapping output"
done

links="$tmp/link-scenes"; data="$tmp/link-data"
mkdir -p "$links/a/data.clean/title" "$data/title"
printf 'original\n' > "$data/title/save"
ln -s "$data/title/save" "$links/a/data.clean/title/shared"
if TEST_HARNESS_CALLED="$tmp/link-called" sh "$fake/tools/macos/bench-scenes.sh" --scenes "$links" --data-dir "$data" --out "$tmp/link-out" --label link --runs 1 -- t.exe > /dev/null 2> "$tmp/err"; then
    fail "accepted a symlink inside a scene save"
fi
[ "$(cat "$data/title/save")" = original ] || fail "altered data before rejecting a scene symlink"
[ ! -e "$tmp/link-called" ] || fail "started a harness with a scene symlink"

linked="$tmp/linked-scenes"; data="$tmp/linked-data"
mkdir -p "$linked" "$data/scene/data.clean/title"
printf 'source\n' > "$data/scene/data.clean/title/save"
ln -s "$data/scene" "$linked/a"
if TEST_HARNESS_CALLED="$tmp/linked-called" sh "$fake/tools/macos/bench-scenes.sh" --scenes "$linked" --data-dir "$data" --out "$tmp/linked-out" --label linked --runs 1 -- t.exe > /dev/null 2> "$tmp/err"; then
    fail "accepted a scene symlink into the data directory"
fi
[ "$(cat "$data/scene/data.clean/title/save")" = source ] || fail "altered a linked source scene"
[ ! -e "$tmp/linked-called" ] || fail "started a harness with a linked source scene"

data="$tmp/fresh-data"; out="$tmp/fresh-output"; called="$tmp/called-fresh"
mkdir -p "$data/title" "$out"
printf 'original\n' > "$data/title/save"
TEST_HARNESS_CALLED="$called" sh "$fake/tools/macos/bench-scenes.sh" --scenes "$tmp/collision-scenes" --data-dir "$data" --out "$out" --label fresh --runs 2 --only a -- t.exe > /dev/null
[ "$(cat "$data/title/save")" = replacement ] || fail "did not restore the synthetic save"
[ -e "$called" ] && [ -d "$out/fresh-a-1" ] && [ -d "$out/fresh-a-2" ] && [ -f "$out/fresh.md" ] || fail "fresh runs did not complete"
[ ! -e "$out/.fresh.rows" ] || fail "temporary rows were not cleaned up"

# Guards: saves stay outside the repository, and 'run' must not follow -- (the harness adds it).
mkdir -p "$tmp/scenes" "$tmp/data"
if sh "$bench" --scenes "$root/tools" --data-dir "$tmp/data" -- t.exe 2> "$tmp/err"; then fail "accepted scenes inside the repository"; fi
grep -q 'outside the repository' "$tmp/err" || fail "scenes inside the repository: unexpected message: $(cat "$tmp/err")"
if sh "$bench" --scenes "$tmp/scenes" --data-dir "$root/target" -- t.exe 2> "$tmp/err"; then fail "accepted a data dir inside the repository"; fi
if sh "$bench" --scenes "$tmp/scenes" --data-dir "$tmp/data" -- run t.exe 2> "$tmp/err"; then fail "accepted 'run' after --"; fi
grep -q "leave 'run' out" "$tmp/err" || fail "'run' after --: unexpected message: $(cat "$tmp/err")"

echo "bench-scenes: ok"
