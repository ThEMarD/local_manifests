#!/bin/bash
# build-queue-report hook — added by `build-queue-report install`; delete this block to stop.
if [ -z "${BUILD_QUEUE_WRAPPED:-}" ] && [ -z "${BUILD_QUEUE_OFF:-}" ]; then
  reporter="${BUILD_QUEUE_REPORTER:-$HOME/.local/bin/build-queue-report}"
  if [ -x "$reporter" ]; then
    BUILD_QUEUE_WRAPPED=1
    export BUILD_QUEUE_WRAPPED
    exec "$reporter" run "$(cd "$(dirname "$0")" && pwd -P)" "$@"
  fi
fi

#
# Serialised Android build wrapper for this machine.
#
# Every tree on this box shares one out-dir budget and one slow SSHD volume, and
# two soong/ninja passes at the same time are what made the machine crawl and
# then die. This wrapper holds a machine-wide flock for the whole build, so a
# second build (any tree, any thread) waits its turn instead of racing.
#
# usage: android-build.sh <lunch-target> [make-target ...]
#   android-build.sh lineage_x2-userdebug bacon
#   android-build.sh lineage_Z01R-bp4a-userdebug bootimage dtboimage
#
# Run it from the root of the tree to build, or point ANDROID_TREE at it.
#
# Keep one real copy of this script in each tree you build, not a symlink back to
# another tree: a tree on another disk, or one that is not mounted, would leave a
# dangling link that breaks the build. Keep the copies identical when editing.
# Environment:
#   JOBS                 ninja job count (default 8, for the 10-core box)
#   BUILD_LOG            log file (default <tree>/<codename>_<make|targets>.log,
#                        rewritten on every build)
#   ANDROID_BUILD_LOCK   lock file (default /tmp/android-build.lock)
#   LOCK_WAIT            seconds to wait for the lock before giving up (exit 75)
#                        (default: wait as long as it takes)
#   OUT_DIR_COMMON_BASE  folder that holds the out dirs, one per tree, created
#                        when missing (default /media/themard/spare/outdir on
#                        this machine, else <tree>/out)
#   CLEAN=1              run `make clean` under the lock before building
#
# ccache is enabled here rather than left to the caller: a pass without it
# changes the compiler command lines, so soong regenerates and the next
# ccache-enabled build recompiles the whole tree (~10k targets).

set -o pipefail

if [ $# -lt 1 ]; then
    echo "usage: $(basename "$0") <lunch-target> [make-target ...]" >&2
    exit 2
fi

# Resolve our own path before cd-ing anywhere: it is needed to re-exec.
SELF=$(readlink -f -- "$0" 2>/dev/null)

LUNCH_TARGET=$1
shift
TARGETS=("$@")
if [ ${#TARGETS[@]} -eq 0 ]; then
    TARGETS=(bacon)
    LOG_NAME=make
else
    # `m systemimage` -> dubai_systemimage.log; several targets join with '-'.
    # printf, not echo, so a target is never read as an option; and anything a
    # target cannot put in a filename (`m out/target/product/x`) becomes '-'
    # rather than turning the log path into a directory.
    LOG_NAME=$(IFS=-; printf '%s' "${TARGETS[*]}")
    LOG_NAME=${LOG_NAME//[^A-Za-z0-9._-]/-}
fi

# Device codename from the lunch target: lineage_dubai-cp2a-userdebug -> dubai
DEVICE=${LUNCH_TARGET#*_}
DEVICE=${DEVICE%%-*}

JOBS=${JOBS:-8}
LOCK=${ANDROID_BUILD_LOCK:-/tmp/android-build.lock}

TREE=${ANDROID_TREE:-$PWD}
if [ ! -f "$TREE/build/envsetup.sh" ]; then
    echo "error: $TREE is not an Android tree (no build/envsetup.sh)" >&2
    exit 2
fi
cd "$TREE" || exit 2

# --- out dir ----------------------------------------------------------------
#
# <tree>/out is the default, as LineageOS documents. Set OUT_DIR_COMMON_BASE to
# put the out dirs somewhere else: every tree then builds into
# $OUT_DIR_COMMON_BASE/<tree dir name>.
#
# OUT_DIR_COMMON_BASE rather than a symlinked out: the clean path runs
# `rm -rf $(OUT_DIR)` (build/make/core/cleanbuild.mk), which would delete a
# symlink and let the build recreate a real out dir on the tree's disk.
#
# This machine uses a spare disk for its out dirs, because the tree's own disk
# is too small for them. The folder is created when it is missing, so a build
# never drops into <tree>/out by accident and fills the small disk. Only when
# the spare disk is not mounted does <tree>/out stay the default.
OUT_DIR_BASE=${OUT_DIR_COMMON_BASE:-/media/themard/spare/outdir}
if [ -z "${OUT_DIR_COMMON_BASE:-}" ] && [ ! -d /media/themard/spare ]; then
    unset OUT_DIR_COMMON_BASE
    echo "warning: /media/themard/spare is not mounted; building into $TREE/out (set OUT_DIR_COMMON_BASE to move it)." >&2
elif mkdir -p -- "$OUT_DIR_BASE" && [ -w "$OUT_DIR_BASE" ]; then
    export OUT_DIR_COMMON_BASE=$OUT_DIR_BASE
    # Once only: the flock re-exec below runs this block again.
    if [ "${ANDROID_BUILD_LOCK_HELD:-0}" != 1 ]; then
        echo "Using out dirs in $OUT_DIR_BASE/<tree dir name>"
    fi
else
    echo "error: $OUT_DIR_BASE is missing and cannot be created, or is not writable." >&2
    echo "error: set OUT_DIR_COMMON_BASE to a writable folder and run again." >&2
    exit 2
fi

# --- log file ---------------------------------------------------------------
#
# One log per device and command, rewritten on every build, so repeated builds
# do not litter the tree with timestamped files: dubai_make.log for a plain
# `m`, dubai_systemimage.log for `m systemimage`, zl1_vendorimage.log.
#
# This is resolved and exported *before* the flock re-exec below: the re-exec
# passes the already-defaulted target list (bacon) as arguments, so a plain `m`
# would otherwise come back looking like `m bacon` in the child.
LOG=${BUILD_LOG:-$TREE/${DEVICE}_${LOG_NAME}.log}
export BUILD_LOG="$LOG"

# --- machine-wide build lock ------------------------------------------------
#
# Only flock(1) holds the lock. This script re-executes itself under
# `flock -o`, which closes the lock fd in the command it runs, so neither the
# build nor anything the build starts ever inherits it. A build daemon that
# outlives a killed build (soong's scandeps_server, nsjail, reproxy, an
# orphaned soong_ui ...) therefore cannot pin the lock, and a dead build
# releases it together with the flock process. Nothing has to guess whether a
# lock is stale, and nothing has to go looking through /proc to clear it.
if [ "${ANDROID_BUILD_LOCK_HELD:-0}" != 1 ]; then
    if [ -z "$SELF" ] || [ ! -f "$SELF" ]; then
        echo "error: cannot re-exec $0 to take $LOCK" >&2
        exit 2
    fi

    if ! flock -n "$LOCK" true 2>/dev/null; then
        if [ -n "${LOCK_WAIT:-}" ]; then
            echo "Another Android build holds $LOCK; waiting up to ${LOCK_WAIT}s..."
        else
            echo "Another Android build holds $LOCK; queueing until it finishes..."
        fi
    fi

    export ANDROID_BUILD_LOCK_HELD=1
    if [ -n "${LOCK_WAIT:-}" ]; then
        exec flock -w "$LOCK_WAIT" -E 75 -o "$LOCK" "$SELF" "$LUNCH_TARGET" "${TARGETS[@]}"
    fi
    exec flock -o "$LOCK" "$SELF" "$LUNCH_TARGET" "${TARGETS[@]}"
fi

LOG=$BUILD_LOG

echo "Build lock acquired ($LOCK)."
echo "Building $LUNCH_TARGET: m -j$JOBS ${TARGETS[*]}  ->  $LOG"

# --- remote execution -------------------------------------------------------
#
# RBE is off. It needs Google Cloud RBE access and an out dir named `out`; here
# it ran every action locally while still paying for the reproxy, the rewrapper
# and the sbox input lists (a build logged "RBE Stats: down 0 B, up 525.95 KB,
# 3 cache hits, 157 local executions"), and soong warns when the out dir is not
# <tree>/out. Forced off so that a stray export in someone's shell cannot turn it
# back on.
export USE_RBE=false
export USE_REWRAPPER=false

# --- soong's ninja backend --------------------------------------------------
#
# siso 1.5.8 resolves `-config_repo_dir` relative to its exec root, and soong
# hands it the absolute <out>/siso_config that comes from OUT_DIR_COMMON_BASE
# below. siso then joins the two and cannot open the file, so every build dies
# at bootstrap with
#   Error: failed to load @config//main.star: open main.star: no such file
# before a single module compiles. Plain ninja has no config repo to load, so
# pick it explicitly; forced rather than defaulted so a stray export in the
# caller's shell cannot turn siso back on.
export SOONG_NINJA=ninja

# --- python bytecode --------------------------------------------------------
#
# build/make/tools/releasetools/**/* is a glob in the build graph, and python
# helpfully drops a __pycache__/ there whenever a build tool runs. Soong caches
# every glob's result (out/soong/build.<product>.ninja.globs, ~90 MB) and only
# stats the recursion roots, so a new .pyc between two builds invalidates the
# glob set and turns the next build's incremental analysis into a full one
# (~20 min, ~20 GB RSS). Nothing here imports from that tree at build time,
# so no bytecode is worth that: refuse to write any.
export PYTHONDONTWRITEBYTECODE=1

# --- ccache -----------------------------------------------------------------
# USE_CCACHE alone is not enough: soong also needs CCACHE_EXEC, and leaving it
# out both disables the cache and marks the build environment as changed.
#
# CCACHE_DIR is set here rather than left to each shell because soong forwards it
# into the compiler sandboxes; without it, a sandboxed ccache would quietly start
# an empty cache of its own instead of using the warm one.
#
# The default is ccache's own: ~/.ccache. This machine also keeps one warm cache
# for every tree, on a disk of its own, and uses it while it is mounted: a cache
# whose disk is gone would be written to the tree's disk instead, or fail and
# take every compile with it.
if [ -z "${CCACHE_DIR:-}" ] && mountpoint -q /media/themard/ccache 2>/dev/null; then
    CCACHE_DIR=/media/themard/ccache/ccache
fi
export CCACHE_DIR=${CCACHE_DIR:-$HOME/.ccache}
export USE_CCACHE=1
CCACHE_EXEC=${CCACHE_EXEC:-$(command -v ccache)}
export CCACHE_EXEC
if [ -z "$CCACHE_EXEC" ]; then
    echo "warning: ccache not found; building without it (this rebuilds much of the tree)" >&2
    unset USE_CCACHE
elif [ -n "${USE_CCACHE:-}" ]; then
    echo "Using ccache: $CCACHE_EXEC (cache $CCACHE_DIR)"
fi

source build/envsetup.sh
lunch "$LUNCH_TARGET" || exit 1

if [ -n "$CLEAN" ]; then
    echo "Cleaning the out dir first..."
    make clean || exit 1
fi

m -j"$JOBS" "${TARGETS[@]}" 2>&1 | tee "$LOG"
