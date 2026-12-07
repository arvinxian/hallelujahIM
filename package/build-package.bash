#!/bin/bash

## PKG_POSTINSTALL_ACTION=logout bash package/build-package.bash

set -e

cd "$(dirname $0)"
PROJECT_ROOT=$(cd ..; pwd)

Version=`date "+%Y%m%d%H%M%S"`
GitHash=`git -C "${PROJECT_ROOT}" rev-parse --short HEAD`

pushd ${PROJECT_ROOT}
sh build.sh
popd

rm -rf /tmp/hallelujahxyIM/build/release/root/
mkdir -p /tmp/hallelujahxyIM/build/release/root
cp -R /tmp/hallelujahxyIM/build/release/hallelujahxyIM.app /tmp/hallelujahxyIM/build/release/root/


# Allow overriding postinstall-action via env var (e.g. PKG_POSTINSTALL_ACTION=logout)
POSTINSTALL_ACTION="${PKG_POSTINSTALL_ACTION:-none}"
sed "s/__POSTINSTALL_ACTION__/${POSTINSTALL_ACTION}/" \
    "${PROJECT_ROOT}/package/PackageInfo" \
    > /tmp/hallelujahxyIM/build/release/PackageInfo

# Input sources must stay in the Input Methods directory when other builds exist.
components=/tmp/hallelujahxyIM/build/release/components.plist
pkgbuild --analyze --root /tmp/hallelujahxyIM/build/release/root "$components"
plutil -replace 0.BundleIsRelocatable -bool false "$components"

pkgbuild \
    --component-plist "$components" \
    --info /tmp/hallelujahxyIM/build/release/PackageInfo \
    --root "/tmp/hallelujahxyIM/build/release/root" \
    --identifier "github.dongyuwei.inputmethod.hallelujahxyIM" \
    --version ${Version} \
    --install-location "/Library/Input Methods" \
    --scripts "${PROJECT_ROOT}/package/scripts" \
    /tmp/hallelujahxyIM-${Version}-${GitHash}.pkg
