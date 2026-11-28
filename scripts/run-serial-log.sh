#!/bin/sh
set -eu

if [ "$#" -ne 1 ] || [ -z "$1" ]; then
    printf '用法: %s <日志文件路径>\n' "$0" >&2
    exit 2
fi

log_file=$1
log_dir=$(dirname -- "$log_file")
mkdir -p -- "$log_dir"

exec picocom --baud 115200 --databits 8 --parity n --stopbits 1 --flow n \
    --logfile "$log_file" /dev/ttyUSB0
