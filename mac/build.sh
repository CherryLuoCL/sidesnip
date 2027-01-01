#!/bin/zsh
# ./build.sh        编译 build/app.noindex/Sidesnip.app（.noindex：系统搜索不收录，免得和装好的混在一起）
# ./build.sh test   编译并运行自动测试
# ./build.sh web    用独立的 Chrome 无痕窗口测试真实网页，在后台跑约 1 分钟，只录那个窗口
# ./build.sh icon   改了 Sources/Logo.swift 之后重新生成程序图标
# ./build.sh live   真实窗口测试，屏幕会闪一下，约 1 秒
# 用本机的“SideSnap Dev”证书签名，重新编译后不用再授权；没有这个证书时用临时签名。
set -eu
cd "${0:A:h}"
mkdir -p build
# 默认的 27.0 SDK 比命令行工具自带的编译器新，编译不过；优先用与系统一致的 26 版。
sdk=/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk
[[ -d "$sdk" ]] || sdk=$(xcrun --show-sdk-path)
flags=(-sdk "$sdk" -swift-version 5 -O -target "$(uname -m)-apple-macosx14.0")
if [[ "${1:-}" == test ]]; then   # ./build.sh test 组名：只跑一组
  swiftc $flags -o build/tests Tests/*.swift $(ls Sources/*.swift | grep -v main.swift)
  [[ -n "${2:-}" ]] && exec build/tests "$2"
  parts=(ui marks join up panes bounce fuzz chat float1 float2 list1 list2 window1 window2 window3 window4 random1 random2 random3 memory)
  for p in $parts; do build/tests $p > build/test-$p.log 2>&1 & done
  wait || true
  for p in long speed; do build/tests $p > build/test-$p.log 2>&1 || true; done      # 一个一个跑，因为要计时
  bad=0
  for p in $parts long speed; do cat build/test-$p.log; tail -1 build/test-$p.log | grep -q "^全部通过" || { bad=1; echo "!! $p 组有问题"; } ; done
  exit $bad
fi
if [[ "${1:-}" == live ]]; then
  swiftc $flags -o build/live Tests/live/main.swift $(ls Sources/*.swift | grep -v main.swift)
  exec build/live
fi
if [[ "${1:-}" == web ]]; then
  # 测试版用同一个标识和证书签名，所以能用已经授权的屏幕录制权限；只录测试窗口那一块。
  t=build/web.noindex/Sidesnip.app
  rm -rf "$t"; mkdir -p "$t/Contents/MacOS"; cp Info.plist "$t/Contents/"
  swiftc $flags -D WEBTEST -o "$t/Contents/MacOS/Sidesnip" Tests/web/main.swift $(ls Sources/*.swift | grep -v main.swift)
  codesign --force --options runtime --sign "SideSnap Dev" "$t"
  node Tests/web/web.mjs "$PWD/$t" "$PWD/build/web/out" "${@:2}"
  exit $?
fi
if [[ "${1:-}" == icon ]]; then
  set=build/AppIcon.iconset; mkdir -p $set
  swiftc $flags -o build/icon Tools/icon/main.swift Sources/Logo.swift Sources/Theme.swift
  build/icon $set ../windows/src/app.ico && iconutil -c icns -o AppIcon.icns $set     # the Windows icon as well
  rm -rf $set build/icon
  exit
fi
app=build/app.noindex/Sidesnip.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/"
cp AppIcon.icns "$app/Contents/Resources/"
swiftc $flags -o "$app/Contents/MacOS/Sidesnip" Sources/*.swift
id="SideSnap Dev"
security find-identity -p codesigning | grep -q "\"$id\"" || id=-
codesign --force --options runtime --sign "$id" "$app"       # runtime：别的程序不能往里塞代码
echo "完成：$PWD/$app"
