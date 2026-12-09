# LineageOS 24.0 local manifests — Motorola sm8845 (avr, vantage)
========================

Manifests and build scripts for LineageOS 24.0 on the Motorola sm8845 platform.

The commands below use the default paths: the tree is `~/android/lineage-24.0`,
the out dir is `<tree>/out`, and the ccache is `~/.ccache`. Any other path works
as well — run the same commands in your own tree.

First read the official build guide. It lists the build dependencies and shows
how to install them: https://wiki.lineageos.org/devices/

Neither avr nor vantage has a page on the wiki yet (both are unreleased), so use
the build page of another Motorola device on LineageOS 24.0. The steps are the
same; only the codename in the lunch target changes.

The manifest files point to the `lineage-24.0-wip1` branch of the
`moto-sm8845` GitHub organization.

Please note! For this readme, I am using a default path of ~/android/lineage-24.0
so change that to whichever path you prefer.

Start from zero:
---------
    mkdir -p ~/android/lineage-24.0 && cd ~/android/lineage-24.0
    repo init -u https://github.com/LineageOS/android.git -b lineage-24.0 --git-lfs
    mkdir -p .repo/local_manifests
    curl -fsSLo .repo/local_manifests/motorola-common.xml https://raw.githubusercontent.com/moto-sm8845/local_manifests/lineage-24.0-wip1/motorola-common.xml
    curl -fsSLo .repo/local_manifests/motorola-sm8845.xml https://raw.githubusercontent.com/moto-sm8845/local_manifests/lineage-24.0-wip1/motorola-sm8845.xml
    repo sync

If you have already synced the LineageOS sources:
----------
    cd ~/android/lineage-24.0
    mkdir -p .repo/local_manifests
    curl -fsSLo .repo/local_manifests/motorola-common.xml https://raw.githubusercontent.com/moto-sm8845/local_manifests/lineage-24.0-wip1/motorola-common.xml
    curl -fsSLo .repo/local_manifests/motorola-sm8845.xml https://raw.githubusercontent.com/moto-sm8845/local_manifests/lineage-24.0-wip1/motorola-sm8845.xml
    repo sync

Building:
----------
    cd ~/android/lineage-24.0
    curl -fsSLO https://raw.githubusercontent.com/moto-sm8845/local_manifests/lineage-24.0-wip1/android-build.sh
    curl -fsSLO https://raw.githubusercontent.com/moto-sm8845/local_manifests/lineage-24.0-wip1/avr_clean_build.sh
    curl -fsSLO https://raw.githubusercontent.com/moto-sm8845/local_manifests/lineage-24.0-wip1/avr_dirty_build.sh
    curl -fsSLO https://raw.githubusercontent.com/moto-sm8845/local_manifests/lineage-24.0-wip1/vantage_clean_build.sh
    curl -fsSLO https://raw.githubusercontent.com/moto-sm8845/local_manifests/lineage-24.0-wip1/vantage_dirty_build.sh
    chmod +x android-build.sh avr_clean_build.sh avr_dirty_build.sh
    chmod +x android-build.sh vantage_clean_build.sh vantage_dirty_build.sh

    ./avr_clean_build.sh   # clean build: wipes the out dir first
    ./avr_dirty_build.sh   # dirty build: keeps the out dir
    ./vantage_clean_build.sh   # clean build: wipes the out dir first
    ./vantage_dirty_build.sh   # dirty build: keeps the out dir

The two `avr_*` and `vantage_*` scripts are only one-line wrappers around `android-build.sh`.
For another device, call the wrapper yourself:

    ./android-build.sh lineage_vantage-cp2a-userdebug bacon

All three scripts must stay in the same folder (the root of the tree), because the
wrappers call `./android-build.sh` from there.

One build at a time:
----------
Every build takes the machine-wide lock `/tmp/android-build.lock` for its whole
run. A second build, from any tree, waits for the lock instead of racing the
first one. This is why the tree's log and the out dir stay consistent.

Paths and settings:
----------
The scripts use the default paths and take these environment variables:

    OUT_DIR_COMMON_BASE   out dirs outside the tree: <base>/<tree dir name>
                          (default: <tree>/out). The folder is created when
                          it is missing.
    CCACHE_DIR            ccache folder (default: ~/.ccache)
    CCACHE_EXEC           ccache binary (default: first ccache in PATH)
    JOBS                  ninja job count (default: 8)
    BUILD_LOG             log file (default: <tree>/<codename>_<targets>.log)
    ANDROID_BUILD_LOCK    lock file (default: /tmp/android-build.lock)
    ANDROID_TREE          tree to build (default: the current directory)
    CLEAN=1               run `make clean` under the lock before the build
    NTFY_TOPIC            ntfy.sh topic for a "build has finished" push
                          (default: none, no notification is sent)

Example:

    OUT_DIR_COMMON_BASE=/media/spare/outdir JOBS=16 ./avr_dirty_build.sh

The out dir is set with `OUT_DIR_COMMON_BASE`, not with a symlinked `out`: a
clean build runs `rm -rf $(OUT_DIR)` and would delete the symlink.

The script makes the `OUT_DIR_COMMON_BASE` folder when it is missing. If it
cannot, it stops with an error instead of building into `<tree>/out`, because
that folder can be on a small disk.

Notifications are off by default. To get a push when a build ends, set
`NTFY_TOPIC`, or write your own topic to a file named `.notify-topic` beside the
scripts (that file is not tracked by git).

Optional: build queue report:
----------
`build-queue-report` prints the build queue of this machine and can push it to a
small site. It is a tool for the machine owner, not needed for a build:

    curl -fsSLO https://raw.githubusercontent.com/moto-sm8845/local_manifests/lineage-24.0-wip1/build-queue-report
    install -Dm755 build-queue-report ~/.local/bin/build-queue-report
    build-queue-report dry-run      # print the snapshot, send nothing

It needs `BUILD_REPORT_URL` and `BUILD_REPORT_TOKEN` before it sends anything.
Without them it only prints, or reports that it cannot send.
