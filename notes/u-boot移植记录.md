# 编译 U-Boot

## 准备源码

### Rockchip U-Boot（`next-dev`）

本轮基于 `code/u-boot` 的 `1c535d65b8509f388d09e49fb6961f49fda35a1d`。板级改动保存在主仓库的 [U-Boot 补丁](../patches/u-boot-aibox-3588s.patch)，可在干净源码上重复应用。构建和打包在临时目录内进行。

从主仓库根目录执行：

```bash
repo=$PWD
work=$(mktemp -d /tmp/aibox-uboot.XXXXXX)
mkdir "$work/u-boot"
git -C code/u-boot archive HEAD | tar -x -C "$work/u-boot"
ln -s "$repo/code/rkbin" "$work/rkbin"
git -C "$work/u-boot" apply "$repo/patches/u-boot-aibox-3588s.patch"
```

### `rkbin` 固件和打包工具

本轮使用 `code/rkbin` 的 `3e288fe814e059dd06833495f845cab04ac20a5c`。打包脚本从 U-Boot 源码目录找同级的 `../rkbin`。

## 准备配置

### `defconfig` 和 `.config` 的作用

`defconfig` 保存板级配置选项。执行 `make aibox-3588s_defconfig` 后，Kconfig 结合该文件和默认值展开完整的 `.config`。SPL 使用 `CONFIG_SPL_*` 控制其独立的功能集合。

### 本项目的配置来源

从本分支 `rk3588_defconfig` 派生。历史 AIBOX 实验中已有一份板级 DTS 和 TF 卡供电改动，本轮复用其方案并在当前固定提交上重新编译。此前的实机验证只覆盖了自编 U-Boot 主体，见本记录最后一节。

### 派生 AIBOX-3588S 板级 `defconfig`

`aibox-3588s_defconfig` 选择 `rk3588-aibox-3588s`，在 SPL 中启用 DM regulator 和固定稳压器驱动。板级配置把版本后缀设为 `-aibox-lab`，保留 3 秒自动启动倒计时。该配置的默认启动命令直接执行 `sysboot mmc 1:2`，加载实验卡上的 extlinux 配置。若命令失败，可在串口进入命令行检查。

## 准备交叉编译工具链

### 安装依赖

本机 Debian 已有 `build-essential`、`gcc-aarch64-linux-gnu`、`binutils-aarch64-linux-gnu`、`bison`、`flex`、`libssl-dev` 和 `device-tree-compiler`。FIT 打包还调用 `rkbin/tools` 下的厂商工具。

### 验证工具链

```bash
aarch64-linux-gnu-gcc -dumpmachine
aarch64-linux-gnu-gcc --version
aarch64-linux-gnu-ld --version
```

本轮使用 AArch64 GCC 14.2.0 和 GNU ld 2.44。厂商基线首次构建时，`-Werror` 使 `charge_animation.c` 的 `maybe-uninitialized` 和 `command.c` 的 `enum-int-mismatch` 中止编译。重试使用 `KCFLAGS=-Wno-error` 保留警告，厂商基线和 AIBOX 版均编译通过。具体日志见 [厂商基线编译](../log/build-uboot-rk3588.log)。

### 在 U-Boot 构建中指定工具链

`make` 使用 `CROSS_COMPILE=aarch64-linux-gnu-`。`make.sh` 接收同样的参数，并写入 `.cc`，供 FIT 脚本嵌套调用 `make.sh itb` 时读取。

## 编译

### 编译厂商基线

在主仓库根目录执行：

```bash
mkdir -p "$work/rk3588-baseline"
make -C code/u-boot O="$work/rk3588-baseline" CROSS_COMPILE=aarch64-linux-gnu- rk3588_defconfig
make -C code/u-boot O="$work/rk3588-baseline" CROSS_COMPILE=aarch64-linux-gnu- KCFLAGS=-Wno-error -j8
```

### 编译 AIBOX-3588S 的 SPL 和 U-Boot 主体

```bash
cd "$work/u-boot"
make aibox-3588s_defconfig
make CROSS_COMPILE=aarch64-linux-gnu- KCFLAGS=-Wno-error -j8
```

### 核对编译产物

`file u-boot spl/u-boot-spl` 均显示为 AArch64 ELF。用于打包的是 `u-boot-nodtb.bin`、`u-boot.dtb` 和 `spl/u-boot-spl.bin`。从 SPL 二进制读到的版本为 `U-Boot SPL next-dev-aibox-lab`，主体是 `U-Boot next-dev-aibox-lab`。

# 编译 U-Boot 设备树

## U-Boot 和 SPL 如何使用设备树

主体用 `u-boot.dtb` 枚举设备，SPL 用裁剪后的 `spl/u-boot-spl.dtb` 完成早期初始化。TF 卡供电节点、GPIO 和 pinctrl 都要在裁剪后的设备树里可用。交给 Linux 的 DTB 取自内核移植产物，路径在 extlinux 的 `fdt` 项指定。

## 当前已有的设备树和原厂启动基线

U-Boot 板级 DTS 复用 `rk3588.dtsi` 和 `rk3588-u-boot.dtsi`。TF 卡电源使能接线与 [Linux 板级 DTSI](../output/results/rk3588-firefly-aibox-3588s.dtsi) 对照。原厂冷启动串口显示 DDR 固件 v1.19、SPL 和 U-Boot 主体均为 `cfe2a22b3e`。原厂 SPL 尝试 `MMC2` 后回退到 `MMC1`。 [原厂启动日志](../log/boot-withoutTF.log)

## 设备树方案与改动

### 调试串口

沿用公共 DTSI 的 UART2，对应 `/serial@feb50000`。Console 实机记录使用 115200 8N1。

### TF 卡供电与 SDMMC

TF 卡由高电平有效的 `GPIO1_A7` 使能 3.3 V 固定电源。SDMMC 使用 4 位总线，频率上限为 25 MHz。公共 MMC 驱动原先只在主体阶段处理 `vmmc-supply`，补丁改用 `CONFIG_IS_ENABLED(DM_REGULATOR)`，使有相应配置的 SPL 也调用稳压器。启用 SPL regulator 后，PWM regulator 只在 SPL 具有 PWM 支持时编入，RK806 的 LDO 表也随使用它的驱动代码编译。

### SPL 启动介质顺序

`/chosen/u-boot,spl-boot-order` 依次指定 SDMMC、eMMC、SPI NAND 和 SPI NOR。这个列表从 SPL 开始执行时才生效。BootROM 选择加载哪份 DDR 固件和 SPL 是上一个阶段的决定。

### 编译与核对 DTB

设备树由上述 `make` 一并编译。主机端已核对 SPL 的串口、启动列表、SDMMC 的供电引用和 25 MHz 频率上限，主体 DTB 的板名为 `Firefly AIBOX-3588S`。

```bash
fdtget u-boot.dtb / model
fdtget spl/u-boot-spl.dtb /chosen stdout-path
fdtget spl/u-boot-spl.dtb /chosen u-boot,spl-boot-order
fdtget spl/u-boot-spl.dtb /mmc@fe2c0000 vmmc-supply
fdtget spl/u-boot-spl.dtb /vcc3v3-sd-regulator gpio
fdtget -t u spl/u-boot-spl.dtb /mmc@fe2c0000 max-frequency
```

# 打包启动镜像

## 准备 DDR 固件、BL31 和 OP-TEE

`RKBOOT/RK3588MINIALL.ini` 指向 DDR 固件 `rk3588_ddr_lp4_2112MHz_lp5_2400MHz_v1.24.bin`。`RKTRUST/RK3588TRUST.ini` 指向 BL31 `rk3588_bl31_v1.56.elf` 和 OP-TEE `rk3588_bl32_v1.23.bin`。这些来自固定版本的 `rkbin`。

## 打包 `idblock.bin` 和 `uboot.img`

在 `"$work/u-boot"` 执行。先打包 ID block，也顺带设置 FIT 脚本所需的 `.cc`。其中 `--spl` 明确选用这次编出来的 SPL。FIT 打包产出的 USB Loader 对应 INI 中的预编译 SPL，TF 卡上的早期启动镜像使用 `idblock.bin`。

```bash
./make.sh --idblock --spl CROSS_COMPILE=aarch64-linux-gnu-
./scripts/fit.sh --ini-trust ../rkbin/RKTRUST/RK3588TRUST.ini \
  --ini-loader ../rkbin/RKBOOT/RK3588MINIALL.ini --chip RK3588
```

## 核对镜像内容和大小

| 产物 | 实测大小 | 内容 |
| --- | ---: | --- |
| `idblock.bin` | 428032 字节（836 扇区） | Rockchip 启动头、DDR 初始化固件、自编 SPL |
| `uboot.img` | 4194304 字节（8192 扇区） | 两份相同的 2 MiB FIT 槽，每份包含自编 U-Boot 主体及 DTB、BL31、OP-TEE |

从 `idblock.bin` 读回的 DDR 和 SPL 数据与各自的输入文件一致。两份 FIT 槽逐字节相同，`tools/dumpimage -l uboot.img` 列出上述组件，按 FIT 中的数据位置和长度计算的六个 SHA-256 均与镜像内记录一致。镜像和 extlinux 配置已归档，并通过 `sha256sum -c SHA256SUMS`。 [产物校验表](../output/results/u-boot/SHA256SUMS) · [打包日志](../log/pack-uboot-aibox.log)

# 写 TF 卡

## 确认 TF 卡分区和镜像写入位置

开发主机识别到 29.3 GiB 的 SD 卡 `/dev/mmcblk0`，逻辑扇区 512 字节。当前 GPT 的第 1 项是名为 `boot` 的 FAT32 分区，起点 LBA 32768，卷标为 `AIBOXBOOT`。使用 [路线图布局](roadmap.md#最终产物在-tf-卡上的布局)。新增 `uboot` 项并与 `boot` 交换 GPT 项号，`boot` 的起点、末尾和文件系统都沿用现有值。

| 起止 LBA | 写入内容 |
| --- | --- |
| 64–899 | `idblock.bin` |
| 16384–24575 | GPT 第 1 分区 `uboot`，写入 `uboot.img` |
| 32768–1081343 | GPT 第 2 分区 `boot`，FAT32 |

## 写入 SPL 和 U-Boot 镜像

先核对卡的设备名、分区范围与挂载点，备份当前 GPT 及 extlinux 配置，卸载 FAT。下面的命令适用于上节的现有布局，从主仓库根目录执行。分区表使用 `sgdisk --verify` 复核，主表与分区范围确认后再写镜像。

```bash
set -e
disk=/dev/mmcblk0
images="$PWD/output/results/u-boot"
lsblk -o PATH,TYPE,SIZE,LOG-SEC,START,PARTLABEL,FSTYPE,MOUNTPOINTS "$disk"
sudo sgdisk --verify "$disk"
sudo sgdisk --backup=/tmp/aibox-tf-before-uboot.gpt "$disk"
cp /media/kailong/AIBOXBOOT/extlinux/extlinux.conf /tmp/aibox-extlinux-before-uboot.conf
sudo umount "${disk}p1"
test -z "$(lsblk -nr -o MOUNTPOINTS "$disk")"
sudo sgdisk --new=2:16384:24575 --typecode=2:8300 --change-name=2:uboot \
  --transpose=1:2 "$disk"
sudo sgdisk --print --verify "$disk"
```

```bash
set -eo pipefail
sudo dd if="$images/idblock.bin" of="$disk" bs=512 seek=64 conv=notrunc,fsync status=none
sudo dd if="$images/uboot.img" of="$disk" bs=512 seek=16384 conv=notrunc,fsync status=none
sudo dd if="$disk" iflag=direct bs=512 skip=64 count=836 status=none | cmp - "$images/idblock.bin"
sudo dd if="$disk" iflag=direct bs=512 skip=16384 count=8192 status=none | cmp - "$images/uboot.img"
```

内核若仍显示旧的分区编号，重新插卡后用 `lsblk` 核对，或用 `sudo blockdev --rereadpt "$disk"` 刷新分区表。

## 写入 Linux 启动文件和 extlinux 配置

主机已比对卡上的 `Image`、自编 Linux DTB 和外部 initramfs，三者与 `output/results` 中的文件一致。GPT 更新后挂载第 2 分区，把 [本轮 extlinux.conf](../output/results/u-boot/extlinux/extlinux.conf) 复制到 `/extlinux/extlinux.conf`，同步、读回比对并卸载。

自编主体的默认命令把 `initrd_high` 设为 `0xffffffffffffffff`，使 `booti` 保留 initramfs 的加载地址。此前用 `initrdmem` 保留原地址可以启动，本轮借这个对照检验正常 extlinux 交接。配置请求 `root=/dev/ram0`，但自动启动实测仍会被 Linux DTB 的 `root=PARTUUID=614e0000-0000` 覆盖。运行中的根文件系统来自成功解包的 initramfs。

## 本次写卡结果

先在同容量稀疏镜像上模拟原有 GPT（含备用 GPT 损坏），验证分区项交换、两个镜像写入及字节读回。随后在实卡写入 extlinux 配置，读回比对后卸载 FAT，保留原 FAT 区域并更新分区项。实卡的 `uboot` 是第 1 分区，范围为 LBA 16384–24575，`boot` 是第 2 分区，范围为 LBA 32768–1081343。绕过页缓存从卡上读回两段镜像，与源文件逐字节一致。

实卡卡尾异常复现。`sgdisk` 报写入完成，再次检查时主表头和主分区项有效，备用表头和备用分区项仍报错。直接读取最后一个扇区 LBA 61439999，其前 8 字节均为 `00`，与预期的 `EFI PART` 签名不同。稀疏镜像上的同一分区操作能修复备用 GPT。现有证据只确认实卡尾部读写异常，原因仍待查。改写前的 GPT 和 extlinux 配置保存在 `/tmp/aibox-tf-backup.hwogUw/`。

## 上板验收

### 冷启动日志与 U-Boot 命令行

盒子断电后插卡，打开 Console 日志，再接电。先抓 DDR 固件版本、SPL 版本、`Trying to boot from MMC2` 和主体版本。预期自编 DDR/SPL 路径应出现 v1.24 和 `U-Boot SPL next-dev-aibox-lab`。只看到主体的 `next-dev-aibox-lab` 时，另看 SPL 版本来判定实际走过的链路。

### 读取 TF 卡并手动启动 Linux

倒计时内按 `Ctrl+C`，从 `=>` 提示符确认卡上文件和加载地址。按下列顺序加载，`filesize` 须在最后一次读取 initramfs 后传给 `booti`。

```text
mmc list
mmc dev 1
mmc part
fatls mmc 1:2 /
load mmc 1:2 ${kernel_addr_r} /Image
load mmc 1:2 ${fdt_addr_r} /rk3588-firefly-aibox-3588s.dtb
load mmc 1:2 ${ramdisk_addr_r} /initramfs-aibox-lab.cpio.gz
fdt addr ${fdt_addr_r}
fdt rm /chosen bootargs
setenv initrd_high 0xffffffffffffffff
setenv bootargs 'earlycon=uart8250,mmio32,0xfeb50000 console=ttyFIQ0 irqchip.gicv3_pseudo_nmi=0 rdinit=/init root=/dev/ram0'
booti ${kernel_addr_r} ${ramdisk_addr_r}:${filesize} ${fdt_addr_r}
```

### 通过 extlinux 自动启动 Linux

首次上电和一次软件重启均自动读取 extlinux、`Image`、自编 Linux DTB 与 initramfs。Linux 解包成功并执行 `/init`。在 BusyBox 中，`uname -r` 返回 `6.1.172`，`/proc/partitions` 显示 TF 卡 `mmcblk1` 的 4 MiB 和 512 MiB 分区。 [自动启动日志](../log/boot-uboot-aibox.log#L156) · [BusyBox 验证](../log/boot-uboot-aibox.log#L1028)

### 拔卡验证原厂 eMMC 启动

在 BusyBox 执行 `/bin/busybox poweroff -f`，断电拔卡后重新上电。原厂 SPL 尝试 `MMC2` 后回退到 `MMC1`，原厂 U-Boot 从 `mmc 0:3` 找到 extlinux，Linux 挂载 `mmcblk0p6`，原厂 Debian 12 进入 `root@firefly` 串口 shell。 [拔卡启动日志](../log/boot-uboot-aibox.log#L3292)

### 实测结果

- **U-Boot 主体通过实板验收，自编 SPL 待验。** 插卡上电运行原厂 DDR v1.19 和 SPL `cfe2a22b3e`。原厂 SPL 从 TF 卡 LBA `0x4000` 读取并校验本轮 FIT，经 BL31 v1.56 和 OP-TEE v1.23 进入 `U-Boot next-dev-aibox-lab`。这与历史备份 `/home/kailong/prj/bk/log/tf-boot.log` 中的介质选择一致。LBA 64 的自编 SPL 已从实卡读回核验，板上普通上电尚未执行该镜像。保留原厂 eMMC 的前提下，仍需找到本机 BootROM 优先选 TF 的方式。Firefly 文档中的 MaskRom 是 USB 下载入口。 [插卡冷启动日志](../log/boot-uboot-aibox.log#L55) · [Firefly 启动模式](https://wiki.t-firefly.com/en/AIBOX-3588S/upgrade_bootmode_rockchip.html)
- **手动 `booti` 与自动 extlinux 均进入 BusyBox。** 这次没有复现此前的 initramfs `invalid magic`。手动轮在加载文件后仅从内存中的 Linux DTB 删除 `/chosen/bootargs`，实测命令行保留 `root=/dev/ram0`。自动轮中，`board_fdt_chosen_bootargs()` 经 `bootargs_add_dtb_dtbo()` 合并 DTB 参数，最终采用其中的 `root=PARTUUID=614e0000-0000`。initramfs 原地址交接在本轮可用，此前故障的具体原因仍待对照验证。 [手动读卡和启动](../log/boot-uboot-aibox.log#L2360) · [手动轮内核命令行](../log/boot-uboot-aibox.log#L2441)
- **备用 GPT 仍异常。** U-Boot 打印 `Repair the backup gpt table OK!`，该分支检查写入返回的扇区数，随后直接打印成功。Linux 枚举同一张卡时依然报告 `Alternate GPT is invalid, using primary GPT.`，与开发主机的直接读回一致。 [Linux GPT 日志](../log/boot-uboot-aibox.log#L846)
