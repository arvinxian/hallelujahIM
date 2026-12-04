echo "Usage: sudo sh dev.sh"
echo "You may need to clean the dir: `rm -rf ~/.hallelujahxyIM`"

sh scripts/get-librime.sh

mkdir -p ${HOME}/.hallelujahxyIM/debug
xcodebuild -workspace hallelujah.xcworkspace -scheme hallelujah -configuration Release CONFIGURATION_BUILD_DIR=${HOME}/.hallelujahxyIM/debug
pkill -9 hallelujahxyIM
sudo rm -rf  /Library/Input\ Methods/hallelujahxyIM.app/
sudo cp -R ${HOME}/.hallelujahxyIM/debug/hallelujahxyIM.app /Library/Input\ Methods/hallelujahxyIM.app
sudo /Library/Input\ Methods/hallelujahxyIM.app/Contents/MacOS/hallelujahxyIM --install
echo "hallelujahxyIM IME is installed and activated. Wait a moment to use it..."
