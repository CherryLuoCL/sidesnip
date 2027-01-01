#!/bin/zsh
# 重新生成官网图片：把软件自己的界面画在示例页面上。需要 Chrome。
set -eu
cd "${0:A:h}"
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
sdk=/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk; [[ -d "$sdk" ]] || sdk=$(xcrun --show-sdk-path)
shot() { "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless=new --user-data-dir="$t/p" --no-first-run --use-mock-keychain --hide-scrollbars --force-device-scale-factor=2 --window-size=$2 --screenshot="$3" "file://$PWD/article.html$1" 2>/dev/null; }
shot '#desk' 1400,800 "$t/desk.png"
shot '' 760,1640 "$t/page.png"
swiftc -sdk "$sdk" -swift-version 5 -target "$(uname -m)-apple-macosx14.0" -o "$t/make" main.swift $(ls ../mac/Sources/*.swift | grep -v main.swift)
"$t/make" "$t/desk.png" "$t/hero.png"
sips -s format jpeg -s formatOptions 82 "$t/hero.png" --out ../docs/img/hero.jpg >/dev/null
sips -s format jpeg -s formatOptions 80 "$t/page.png" --out ../docs/img/page.jpg >/dev/null
iconutil -c iconset -o "$t/i.iconset" ../mac/AppIcon.icns
sips -z 256 256 "$t/i.iconset/icon_512x512@2x.png" --out ../docs/img/icon.png >/dev/null
ls -la ../docs/img
