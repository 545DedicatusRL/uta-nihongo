#!/bin/sh
# Xcode 每次编译时运行：把网页那一半拷进 App 包里的 web/ 文件夹（App/WebHost.swift 从那里读）。
#   web/public    ← public/            界面
#   web/server    ← server/*.js        「服务端」代码，原样
#   web/kuromoji  ← node_modules/kuromoji 的浏览器版和词典
#   web/ios       ← ios/web/           Node 的替身
set -e
SRC="${SRCROOT}/.."
DST="${TARGET_BUILD_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}/web"
if [ ! -f "$SRC/node_modules/kuromoji/build/kuromoji.js" ]; then
  echo "error: 找不到分词库。先在项目根目录运行一次 npm install" >&2
  exit 1
fi
mkdir -p "$DST/public" "$DST/server" "$DST/kuromoji/build" "$DST/kuromoji/dict" "$DST/ios"
rsync -a --delete "$SRC/public/" "$DST/public/"
rsync -a --delete --include='*.js' --exclude='*' "$SRC/server/" "$DST/server/"
rsync -a "$SRC/node_modules/kuromoji/build/kuromoji.js" "$DST/kuromoji/build/"
rsync -a --delete "$SRC/node_modules/kuromoji/dict/" "$DST/kuromoji/dict/"
rsync -a --delete "$SRC/ios/web/" "$DST/ios/"
