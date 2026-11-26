# Firefly AIBOX-3588S U-Boot 与 Linux 启动移植记录

2026 年 11 月 26 日完成了首轮 TF 卡实机验收。Firefly AIBOX-3588S 从实验卡进入自编 U-Boot，手动读取同一张卡上的内核、设备树和 initramfs，启动到 BusyBox shell。实验卡承载自编启动镜像与 Linux 文件，板载 eMMC 保留原厂启动链。

前期使用原厂 U-Boot 启动自编 Linux 的详细过程见 [AIBOX-3588S 移植学习与调试全过程记录](AIBOX-3588S-移植学习与调试全过程记录.md)。这里记录从选取 U-Boot 源码到自编启动链首次引导 Linux 的操作和排障过程。

## 1. 板卡基线与源码选择

原厂上电日志记录了 LPDDR5 2400 MHz、16 GiB、DDR 固件 v1.19、BL31 v1.51、OP-TEE v1.20，以及 U-Boot 2017.09 的 `cfe2a22b3e`。实机串口使用 UART2（`0xfeb50000`），原厂日志用 115200、无流控采集。原厂 U-Boot 中 MMC 0 是 eMMC，MMC 1 是 TF 卡。Linux 内核用独立的设备枚举，设备名要在 Linux 中重新确认。 [原厂串口日志](log/picocom-boot-115200.log)

最初讨论用上游 U-Boot 做基线。开发机尝试访问 GitHub 时遇到本地代理 `localhost:10808` 无法连接。随后用户准备了 Rockchip 厂商 U-Boot 与 `rkbin`，按厂商的 `make.sh` 和 `rk3588_defconfig` 继续。两个仓库在工作区中并列，供打包脚本从 `../rkbin` 查找工具和固件。

| 项目 | 本次使用 |
| --- | --- |
| U-Boot 源码 | `rockchip-linux/u-boot`，`next-dev`，`1c535d65b8509f388d09e49fb6961f49fda35a1d`，含本地板级修改 |
| 固件与打包工具 | `rockchip-linux/rkbin`，`3e288fe814e059dd06833495f845cab04ac20a5c` |
| 主机工具链 | Debian，`aarch64-linux-gnu-gcc` 14.2.0，GNU Make 4.4.1 |
| 实验卡 DDR 固件 | `rk3588_ddr_lp4_2112MHz_lp5_2400MHz_v1.24.bin` |
| 实验卡 FIT 固件 | BL31 v1.56，OP-TEE v1.23，由 `RK3588TRUST.ini` 选择 |
| Linux 验收文件 | Linux `6.1.172-aibox-lab`、默认 PCIe 版 AIBOX DTB、BusyBox initramfs |

## 2. 编通厂商 RK3588 基线

在 `u-boot/` 下执行了厂商基线构建。Bash 的 `set -o pipefail` 让编译失败能通过管道返回。脚本参数 `rk3588` 选择 `rk3588_defconfig`，`CROSS_COMPILE=` 指定交叉工具链前缀。 `2>&1` 合并标准错误和标准输出，`tee` 同时显示和保存日志。

```bash
set -o pipefail
./make.sh rk3588 CROSS_COMPILE=aarch64-linux-gnu- 2>&1 | tee build-rk3588.log
```

首次运行开头提示 `.config` 不存在，随后 defconfig 成功生成。构建实际在两个目标文件处中断。

| 报错 | 定位与处理 |
| --- | --- |
| `charge_animation.c` 中 `soc` 和 `current` 的 `-Werror=maybe-uninitialized` | GCC 14 报告这两个变量可能在初始化前被读取。用 `-Wno-error=maybe-uninitialized` 保留诊断并降为警告。 |
| `common/command.c` 中 `cmd_process()` 的 `-Werror=enum-int-mismatch` | 头文件声明返回 `int`，实现返回 `enum command_ret_t`。用 `-Wno-error=enum-int-mismatch` 降为警告。 |

通过 `KCFLAGS` 传入这两个选项后重编，生成 `u-boot.dtb`、约 330 KiB 的基线 SPL、4 MiB 的 `uboot.img`，以及默认 Loader。此处采用编译参数作为主机兼容处理，两处 C 代码诊断仍留待独立修正。 [首次失败日志](u-boot/build-rk3588.log) · [基线成功日志](u-boot/build-rk3588-retry.log)

```bash
KCFLAGS='-Wno-error=maybe-uninitialized -Wno-error=enum-int-mismatch' \
  ./make.sh rk3588 CROSS_COMPILE=aarch64-linux-gnu- \
  2>&1 | tee build-rk3588-retry.log
```

## 3. 派生 AIBOX 配置并适配 TF 卡电源

先从 `rk3588_defconfig` 派生 `configs/aibox-3588s_defconfig`，将 `CONFIG_DEFAULT_DEVICE_TREE` 指向 `rk3588-aibox-3588s`。以 `rk3588-evb.dts` 为初始模板，在 `arch/arm/dts/rk3588-aibox-3588s.dts` 设置板名 `Firefly AIBOX-3588S`。这一版继续使用厂商 RK3588 通用 DTSI。编译后用 `fdtget` 对主体和 SPL DTB 检查了 `/model`、`/serial@feb50000/status` 和 `/mmc@fe2c0000/status`。两份 DTB 都返回板名，两个设备的状态均为 `okay`。 [板级 defconfig](u-boot/configs/aibox-3588s_defconfig) · [板级 DTS](u-boot/arch/arm/dts/rk3588-aibox-3588s.dts) · [首次板级构建日志](u-boot/build-aibox-3588s.log)

板级 Linux DTS 显示 TF 卡电源由 `GPIO1_A7` 高电平使能，信号供电来自 RK806 的 `PLDO_REG5`。这轮在 U-Boot DTS 加入由该 GPIO 控制的 3.3 V 固定电源，将其接到 SDMMC 的 `vmmc-supply`，保留时钟、数据和卡检测 pinctrl，并将试验频率限制为 25 MHz。用 `u-boot,dm-spl` 将电源节点、GPIO 和新增引脚配置保留到 SPL。RK806 信号供电的独立控制留待验证。 [板级电源参考](device_tree/rk3588-firefly-aibox-3588s.dtsi) · [RK806 电源参考](device_tree/rk3588-firefly-rk806-single.dtsi)

defconfig 启用了 `CONFIG_SPL_DM_REGULATOR` 和 `CONFIG_SPL_DM_REGULATOR_FIXED`。在 MMC 的 `mmc_power_init()` 中，改用 `CONFIG_IS_ENABLED(DM_REGULATOR)` 检查当前阶段的驱动配置，使 SPL 也能查询和使能 `vmmc-supply`。 [MMC 供电代码](u-boot/drivers/mmc/mmc.c)

启用 SPL 电源驱动后依次解决了两处构建问题。

1. **RK806 电压表编译报错。** `rk806_nldo[]`、`rk806_pldo[]` 的引用受 `ENABLE_DRIVER` 控制，SPL 编译时没有这些引用，GCC 将未使用的常量表报告为错误。把两个表也放到 `#ifdef ENABLE_DRIVER` 下。 [RK806 驱动](u-boot/drivers/power/regulator/rk8xx.c) · [失败日志](u-boot/build-aibox-sd-power.log)
2. **SPL PWM 链接报错。** regulator 目录同时编进了 `pwm_regulator.o`，当时的 SPL 缺少 PWM 支持，链接报 `pwm_set_enable`、`pwm_set_invert`、`pwm_set_config` 未定义。修改构建条件，让 SPL 只在 `CONFIG_SPL_PWM_SUPPORT=y` 时编入 PWM regulator。 [regulator Makefile](u-boot/drivers/power/regulator/Makefile)

修复后用 AIBOX 配置重新编译和打包。检查到 SPL DTB 的 `vmmc-supply` 和电源节点的 `phandle` 都是 `0x1000002b`，GPIO 属性末两项为 `7 0`，对应 GPIO1 的第 7 脚、高电平有效。交叉工具链的 `nm` 还确认 SPL 链接了 `device_get_supply_regulator` 和 `fixed_regulator_set_enable`。 [重编日志](u-boot/build-aibox-sd-power-retry.log)

```bash
KCFLAGS='-Wno-error=maybe-uninitialized -Wno-error=enum-int-mismatch' \
  ./make.sh aibox-3588s CROSS_COMPILE=aarch64-linux-gnu- \
  2>&1 | tee build-aibox-sd-power-retry.log
```

## 4. 打包含自编 SPL 的启动镜像

默认生成的 USB Loader 由 `RK3588MINIALL.ini` 打包，其中 `FlashBoot` 指向 `rkbin` 的预编译 SPL v1.14。为了让 TF 卡使用刚编译的 SPL，另用 `--idblock --spl` 打包。 `--idblock` 调用 Rockchip SD 启动镜像打包流程，`--spl` 选择本地 `spl/u-boot-spl.bin`，`CROSS_COMPILE=` 仍指定工具链前缀。 [Loader INI](rkbin/RKBOOT/RK3588MINIALL.ini) · [打包日志](u-boot/pack-aibox-idblock.log)

```bash
./make.sh --idblock --spl CROSS_COMPILE=aarch64-linux-gnu- \
  2>&1 | tee pack-aibox-idblock.log
```

打包输出记录了 DDR 固件路径、自编 SPL 路径，以及 Boot Data Size 346112 字节。该值是镜像里的对齐后大小。可用于复查的本地文件如下。

| 产物 | 大小 | SHA-256 |
| --- | ---: | --- |
| `idblock.bin` | 428032 字节 | `a238d859b9aea436df929aa49f48bc9c012c2b73bcff7504f01880b48e57e13e` |
| `uboot.img` | 4194304 字节 | `9be03300bf7a88550033e8dcee482a0bffa1651b9936c742cdaf79a83b31dff0` |
| `spl/u-boot-spl.bin` | 344672 字节 | `c91a1bbfad251da653ee7b7ab210c22a6a9e6d2b5d2a58d83c0858c59a9ed10f` |

## 5. 重做 TF 卡并处理备用 GPT 错误

使用的 TF 卡在主机上是 `/dev/mmcblk0`，容量约 29.3 GiB，逻辑扇区 512 字节。原 FAT 分区从第 32 扇区开始，直接在第 64 扇区写 `idblock.bin` 会覆盖该分区。先备份原来的三个 Linux 文件，再卸载并重建 GPT。

SPL 按 GPT 名称查找 `uboot`，并从该分区起点加载 FIT。找不到或加载失败时会尝试固定扇区 `0x4000`。无 `misc` 时，A/B 逻辑使用原分区名 `uboot`。将分区放在 `16384s` 后，两条路径都落在同一地址。 [SPL 加载代码](u-boot/common/spl/spl_mmc.c) · [SPL A/B 名称逻辑](u-boot/common/spl/spl_ab.c)

| 位置 | 写入内容 |
| --- | --- |
| LBA 64，32 KiB | `idblock.bin` |
| LBA 16384–24575，8 MiB 起 | GPT 第 1 分区 `uboot`，原始写入 `uboot.img` |
| LBA 32768，16 MiB 起 | GPT 第 2 分区 `boot`，后续格式化为 FAT32 |

重新制卡时先用 `lsblk` 确认设备名、逻辑扇区和挂载状态。下面的 `mklabel gpt` 会重建目标卡分区表。 `parted --script` 使用非交互模式，`mkpart` 参数包含 GPT 分区名和起止位置，`fat32` 给分区设置对应类型，实际 FAT32 由后面的 `mkfs.vfat` 创建。 `unit s print` 按扇区打印布局。 `sudo` 提供整盘访问权限。

```bash
sudo parted --script /dev/mmcblk0 \
  mklabel gpt \
  mkpart uboot 8MiB 12MiB \
  mkpart boot fat32 16MiB 100%
sudo parted --script /dev/mmcblk0 unit s print
```

`parted print` 能列出正确的分区范围，但报告备用 GPT 损坏。 `sgdisk -v` 确认主表头和条目正常，备用表头和条目的校验失败。用 `sgdisk -e` 将备用结构写回卡尾，执行 `sync` 后再用 `-v` 仍得到相同错误。读取最后一扇区时，开头是 `b3 d3 91 aa 2c 59 2a f8`，缺少 `EFI PART` 签名。内核日志重复报告 `Alternate GPT is invalid, using primary GPT`，原因未定位到卡或读卡器。

用户选择继续用同一张卡。主 GPT 可读，同时 SPL 有固定扇区路径。写卡和读回比对采用以下命令。 `dd` 的 `if=` 和 `of=` 分别指定输入与输出，`bs=512` 使用 512 字节块，`seek=` 跳过输出块，`skip=` 跳过输入块，`count=` 限定读取块数。 `conv=fsync` 在写入结束前刷新数据。 `status` 控制进度或统计输出。 `cmp -` 将标准输入与本地文件逐字节比较。读回的原始比对输出未保存在仓库。

```bash
set -o pipefail
sudo dd if=idblock.bin of=/dev/mmcblk0 bs=512 seek=64 conv=fsync status=progress
sudo dd if=uboot.img of=/dev/mmcblk0 bs=512 seek=16384 conv=fsync status=progress
sudo dd if=/dev/mmcblk0 bs=512 skip=64 count=836 status=none | cmp - idblock.bin
sudo dd if=/dev/mmcblk0 bs=512 skip=16384 count=8192 status=none | cmp - uboot.img
```

## 6. 第一次冷启动到自编 U-Boot

实验卡插到断电的盒子后冷启动，通过 `Ctrl+C` 进入 `=>`。用户贴出的串口日志包含以下证据。

```text
U-Boot next-dev-g1c535d65b85-260728-dirty #kailong (Nov 26 2026 - 15:43:50 +0800)
Model: Firefly AIBOX-3588S
DRAM:  16 GiB
mmc@fe2c0000: 1, mmc@fe2e0000: 0
Repair the backup gpt table OK!
Bootdev(atags): mmc 1
MMC1: Legacy, 25Mhz
PartType: EFI
No misc partition
Failed to get kernel dtb, ret=-22
Net:   No ethernet found.
Hit key to stop autoboot('CTRL+C'):  0
=> <INTERRUPT>
```

版本、板名和启动设备表明自编 U-Boot 主体从 TF 启动，SDMMC 已在 25 MHz 工作。日志中的 GPT 修复提示记录了板端行为，主机端是否能同时验证两份 GPT 仍待复测。空的实验卡上出现 `No misc partition` 和自动获取 Linux DTB 失败，随后仍能进入命令行。U-Boot 网口和 OTP 序列号读取留待适配。当前贴出的日志从 U-Boot 主体开始，自编 SPL 的实机版本横幅仍需完整上电日志补齐。

## 7. 用自编 U-Boot 启动 Linux

首次进入串口后，把卡插回主机。确认 `mmcblk0p1` 为 4 MiB 的 `uboot`，`mmcblk0p2` 为未格式化的 `boot`。然后准备第 2 分区。 `mkfs.vfat` 创建 FAT 文件系统，`-F 32` 选择 FAT32，`-n AIBOXBOOT` 设置卷标。把备份的三个文件复制到卷根目录。

```bash
sudo mkfs.vfat -F 32 -n AIBOXBOOT /dev/mmcblk0p2
```

- `Image`
- `rk3588-firefly-aibox-3588s.dtb`
- `initramfs-aibox-lab.cpio.gz`

Linux 板级配置来自原厂 headers 包，随后集成到公开 Rockchip 6.1.172 内核。前期上板时，通用 PMIC 引脚组和 USB 电源使能都使用了 `GPIO0_PC1`，造成 RK806 的引脚配置冲突。板级 DTSI 将 PC1 从 PMIC 引脚组移除，随后在默认 PCIe 版 DTB 上确认 RK806 和 TF 卡恢复识别。本轮使用这份修正后的 Linux DTB。 [板级源码来源](AIBOX-3588S-移植学习与调试全过程记录.md#7-采集-boot恢复原始板级源码) · [PMIC 修复记录](AIBOX-3588S-移植学习与调试全过程记录.md#19-修复-pmic-引脚冲突并重编-dtb)

前期用原厂 U-Boot 启动同一内核时，常规 `booti` ramdisk 参数路径中，U-Boot 手动读到的 gzip 文件头为 `1f 8b`，Linux 解包时却读到 `3d 8f`。一次失败启动随后进入 eMMC Debian，触发了板载文件系统扩展。对照试验禁用 Linux DTB 中的 eMMC 控制器，改用 `/chosen` 传递 initramfs 起止地址，并保留这段内存后成功。异常的精确根因尚未定位。这轮沿用已验证的 DTB 方案，实验卡的文件位置改为 `mmc 1:2`。 [前期失败与排查](AIBOX-3588S-移植学习与调试全过程记录.md#15-首次手动启动新内核运行但-initramfs-失败并回退到-emmc) · [已验证方案](AIBOX-3588S-移植学习与调试全过程记录.md#17-对照试验成功由-dtb-指定-initramfs)

```text
ls mmc 1:2 /
printenv kernel_addr_r fdt_addr_r ramdisk_addr_r
load mmc 1:2 ${kernel_addr_r} /Image
load mmc 1:2 ${fdt_addr_r} /rk3588-firefly-aibox-3588s.dtb
load mmc 1:2 ${ramdisk_addr_r} /initramfs-aibox-lab.cpio.gz
printenv filesize
```

`ls` 列出第 2 分区根目录，`printenv` 读取环境变量，`load` 的参数为接口、设备与分区、内存目标地址和文件路径。加载顺序保证最后的 `filesize` 对应 initramfs。下面使用的三个地址依次为 `0x00400000`、`0x08300000`、`0x0a200000`，initramfs 大小为 `0x1106ae`（1115822 字节）。如果地址或文件大小不同，先重算 initramfs 的结束地址和保留区。加载或 DTB 修改失败时停在该步骤。

```text
fdt addr ${fdt_addr_r}
fdt resize 1000
fdt set /mmc@fe2e0000 status disabled
fdt set /chosen linux,initrd-start <0x0 0x0a200000>
fdt set /chosen linux,initrd-end <0x0 0x0a3106ae>
fdt rsvmem add 0x0a200000 0x1106ae
setenv bootargs 'earlycon=uart8250,mmio32,0xfeb50000 console=ttyFIQ0 irqchip.gicv3_pseudo_nmi=0 rdinit=/init'
booti ${kernel_addr_r} - ${fdt_addr_r}
```

`fdt addr` 选中内存中的 Linux DTB，`fdt resize 1000` 给新增属性预留空间。第一个 `fdt set` 禁用本次 Linux 启动中的 eMMC 控制器，后两条写入 initramfs 的起止地址，结束地址不含该字节。 `fdt rsvmem add` 接收起始地址和长度，保留 initramfs 所在内存。 `setenv bootargs` 为本次启动设置早期串口、正式控制台、中断参数和 `rdinit=/init`。 `booti` 的参数依次为 ARM64 内核地址、ramdisk 参数、DTB 地址。`-` 表示省略独立的 ramdisk 参数，Linux 从传入的 DTB 读取 initramfs 位置。

用户在实机确认进入 BusyBox。这一轮通过串口手动启动，沿用了前期实验的内核文件。前期还单独验证过 8 核上线、RK806 识别、TF 卡 FAT32 只读挂载、RTL8211F 千兆全双工链路、DHCP 和主机到盒子的 ping。 [前期内核实机成果](AIBOX-3588S-移植学习与调试全过程记录.md#24-当前成果限制与后续工作)

## 8. 验收范围与后续工作

- **启动链证据。** 已确认自编 U-Boot 主体从 TF 卡启动并进入自编 Linux。需要补录 DDR、SPL、BL31、U-Boot 和 Linux 的完整上电日志，并做多轮冷启动。
- **自动启动与持久系统。** 当前由串口手动启动 BusyBox initramfs。待固化 TF 自动启动配置，准备持久根文件系统，并部署与内核版本匹配的模块。eMMC 部署属于后续阶段。
- **存储和板级供电。** 待复查备用 GPT、TF 长时读写、Linux 下 eMMC，以及 RK806 的 SD 信号供电。实际 PMIC 关机断电、休眠和唤醒未验收。
- **网络和其他外设。** U-Boot 网口未识别。Linux DNS、外网和吞吐未验收。HDMI、GPU、NPU、音视频、USB 各端口、PCIe/SATA 等仍需按目标用途测试。
- **版本归档。** 上表记录了当前工作区的产物校验值。 `u-boot/` 和 `rkbin/` 是单独检出的源码树，仓库根目录忽略这两个目录。需要在另一台主机复现时，应同时保存厂商源码提交、上述板级与驱动改动，以及对应的构建和串口日志。
