#!/bin/bash
#
# Clean build of lineage_vantage-cp2a-userdebug.
#
# The build is run by ./android-build.sh (the shared build wrapper, copied into
# each tree): it takes /tmp/android-build.lock for the whole build, so builds
# started from any tree or chat thread queue instead of racing, and it does one
# lunch plus one `m -j8` - no breakfast/brunch, which would be a second soong
# pass. Not run with `exec` because of the notification below.
#

# we want all compiler messages in English
export LANGUAGE=C

cd "$(dirname "$0")" || exit 1

# wipe the out dir; the clean itself runs under the build lock
export CLEAN=1

./android-build.sh lineage_vantage-cp2a-userdebug bacon
rc=$?

# Optional push when the build ends: set NTFY_TOPIC to your own ntfy.sh topic, or
# write one to .notify-topic beside this script (that file is not tracked). With
# neither, nothing is sent.
topic=${NTFY_TOPIC:-}
if [ -z "$topic" ] && [ -r .notify-topic ]; then
    read -r topic < .notify-topic
fi
if [ -n "$topic" ]; then
    curl -fsS -d "vantage build has finished running!" "https://ntfy.sh/$topic" >/dev/null || true
fi

exit $rc
