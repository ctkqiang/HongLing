# frozen_string_literal: true

# 预编译二进制入口：Tebako 镜像根目录下保留 lib/ 与 data/，把 lib 加入加载路径后交给 HongLing CLI。
$LOAD_PATH.unshift(File.expand_path("lib", __dir__))
require "hongling"

exit HongLing.call(ARGV)
