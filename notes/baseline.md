# 采集 AIBOX-3588S 原厂基线

在移植内核前，从原厂 eMMC 启动一次。关机后拔掉实验 TF 卡，以便确认采集到的是原厂系统。以下命令读取原厂文件和配置，采集文件写到盒子的 `/tmp` 和开发主机。

## 1. 抓取上电串口日志（开发主机）

将 USB-C 数据线接到盒子标有 `Console` 的接口。在仓库根目录执行，按设备列表修改 `serial_port`。

```bash
# 列出 USB 串口的设备链接及其实际设备名。
ls -l /dev/serial/by-id/
# 指定 Console 对应的串口设备。按上一步的输出修改示例值。
serial_port=/dev/ttyUSB0
# 用当前日期和时间为本轮采集生成目录名。
baseline_dir="artifacts/baseline/$(date +%Y%m%d-%H%M%S)"
# 创建采集目录及缺失的父目录。
mkdir -p "$baseline_dir"
# 以 115200 波特率、8 数据位、无校验、1 停止位、无流控连接串口，并保存接收内容。
picocom --baud 115200 --databits 8 --parity n --stopbits 1 --flow n \
  --logfile "$baseline_dir/picocom-boot-115200.log" "$serial_port"
```

打开串口后给盒子上电，等到 Debian 登录提示或 shell，再按 `Ctrl+A`、`Ctrl+X` 退出。若无 `/dev/serial/by-id/`，用 `ls /dev/ttyUSB* /dev/ttyACM*` 查看实际设备。串口设置见 [Firefly 硬件功能使用](https://community.t-firefly.com/docs/products/computers/AIBOX-3588S/software-development/board-usage)，日志选项见 [picocom 手册](https://github.com/npat-efault/picocom/blob/master/picocom.1)。

若确认固件和启动配置与历史记录一致，可以在同一主机终端创建 `baseline_dir` 后跳过 `picocom`，直接复用原厂日志。

```bash
# 从指定 Git 提交读取原厂串口日志，并写入本轮采集目录。
git show 7c71d85:log/picocom-boot-115200.log > "$baseline_dir/picocom-boot-115200.log"
```

如需记录 U-Boot 环境，另开一次串口采集，将 `--logfile` 改为 `"$baseline_dir/uboot-env.log"`。上电时按 `Ctrl+C` 中断自动启动，在 `=>` 下执行 `printenv bootcmd boot_targets bootargs`，查看自动启动命令、介质搜索顺序和当前内核参数。采集完可用 `run bootcmd` 执行自动启动命令，继续原厂启动。

## 2. 保存运行信息和 `/boot`（盒子的原厂 Debian）

登录原厂系统后，在同一终端执行以下命令。若以 `root` 登录且系统没有 `sudo`，去掉命令中的 `sudo`。

```bash
# 在 /tmp 创建本轮独有的临时目录，并记下其路径。
capture_dir=$(mktemp -d /tmp/aibox-baseline.XXXXXX)
# 创建存放运行时信息的子目录。
mkdir "$capture_dir/runtime"
# 保存运行中的内核版本、构建信息和 CPU 架构。
uname -a > "$capture_dir/runtime/uname.txt"
# 保存操作系统的发行版和版本信息。
cat /etc/os-release > "$capture_dir/runtime/os-release"
# 保存本次启动实际传给 Linux 的内核参数。
cat /proc/cmdline > "$capture_dir/runtime/cmdline.txt"
# 去掉设备树 model 属性末尾的 NUL 字节，保存板卡型号文本。
tr -d '\000' < /proc/device-tree/model > "$capture_dir/runtime/model.txt"
# 保存块设备、分区标签、文件系统和挂载点，用于辨认 eMMC。
lsblk -o NAME,PATH,SIZE,TYPE,FSTYPE,PARTLABEL,MOUNTPOINT > "$capture_dir/runtime/lsblk.txt"
# 查出包含 /boot 的文件系统及其挂载来源。
findmnt --target /boot > "$capture_dir/runtime/boot-mount.txt"
# 以管理员权限读取当前内核消息缓冲区并保存。
sudo dmesg > "$capture_dir/runtime/dmesg.txt"

# 检查当前内核是否通过 /proc 导出了编译配置。
if [ -e /proc/config.gz ]; then
  # 复制原始压缩配置，供后续对比内核选项。
  cp /proc/config.gz "$capture_dir/runtime/kernel.config.gz"
fi
# 以管理员权限检查内核是否导出了启动时收到的 DTB。
if sudo test -e /sys/firmware/fdt; then
  # 按原始二进制格式保存 DTB，供后续反编译和比对。
  sudo cat /sys/firmware/fdt > "$capture_dir/runtime/running.dtb"
fi

# 显示设备和挂载信息，供下一步确认 eMMC 的整盘设备名。
cat "$capture_dir/runtime/lsblk.txt" "$capture_dir/runtime/boot-mount.txt"
```

确认 eMMC 的整盘设备名。上次原厂 Linux 识别为 `/dev/mmcblk0`，按本次 `lsblk` 输出修改下方变量。

```bash
# 指定 eMMC 整盘设备，供分区表导出使用。
emmc=/dev/mmcblk0
# 以可读文本导出 eMMC 的分区表。
sudo sfdisk --dump "$emmc" > "$capture_dir/runtime/emmc-partitions.txt"
# 将 /boot 和采集到的 runtime 目录打包为一份 gzip 归档。
sudo tar -czf - -C / boot -C "$capture_dir" runtime > "$capture_dir/aibox-baseline.tar.gz"
# 打印归档的完整路径，供开发主机上的 scp 命令使用。
printf '%s\n' "$capture_dir/aibox-baseline.tar.gz"
```

归档保留 `/boot` 中的符号链接。检查 `extlinux.conf` 指向的 `Image`、DTB 和 initrd 是否都在归档里，另存指向归档外的目标。如果原厂 `linux-headers-6.1-arm64_arm64.deb` 存在于 `/boot` 之外，也一并保存。上次从该包提取了板级 DTS/DTSI。

## 3. 复制和验收（开发主机）

回到第一步的主机终端，将 `box_login` 和 `remote_archive` 改为实际值。

```bash
# 指定盒子的 SSH 登录用户名和 IP 地址。
box_login=firefly@192.168.1.100
# 填入盒子上一步打印的归档路径。
remote_archive=/tmp/aibox-baseline.XXXXXX/aibox-baseline.tar.gz
# 通过 SSH 将归档复制到本轮采集目录。
scp "$box_login:$remote_archive" "$baseline_dir/"

(
  # 在子 shell 中进入采集目录，后续检查使用相对路径。
  cd "$baseline_dir" &&
  # 读取压缩归档并将文件列表保存到 archive-files.txt。
  tar -tzf aibox-baseline.tar.gz > archive-files.txt &&
  # 将归档里的原厂启动配置打印到终端，供核对内核、DTB 和 initrd 路径。
  tar -xOzf aibox-baseline.tar.gz boot/extlinux/extlinux.conf &&
  # 为归档和串口日志生成 SHA-256 清单，便于后续核对文件完整性。
  sha256sum aibox-baseline.tar.gz picocom-boot-115200.log > SHA256SUMS &&
  # 按清单重新计算并核对两个文件的摘要。
  sha256sum -c SHA256SUMS
)
# 将串口原始日志按文本搜索，打印各启动阶段的标志及行号。
rg -a -n 'DDR |U-Boot SPL|BL31:|Starting kernel|Run /init|Debian GNU/Linux|login:|root@firefly' \
  "$baseline_dir/picocom-boot-115200.log"
```

核对归档里的 `extlinux.conf`、它引用的启动文件，以及 `runtime/` 中的采集信息。串口日志应覆盖 DDR、SPL、BL31、U-Boot、Linux 和用户空间。
