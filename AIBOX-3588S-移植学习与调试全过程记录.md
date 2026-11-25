# Firefly AIBOX-3588S 移植学习与调试全过程记录

记录范围：从资料收集、启动链分析、原厂系统取证，到公开 Rockchip 内核适配、BusyBox 最小系统启动、PMIC/TF 卡/网口验证，以及当前 Windows 网络共享排查。



本文区分“主机编译通过”“实机验证通过”“推测”和“待验证”。文中历史失败命令用于复盘；重新启动应使用第 19 节的已验证流程。

## 1. 起点：收集盒子资料，确定学习目标

用户希望用 Firefly AIBOX-3588S 学习 U-Boot 移植和 Linux 内核移植，要求资料下载到 `documents/`，在线入口整理为 Markdown。

完成的工作：

- 收集 AIBOX 及其对应 Core-3588SJD4 AI 的官方说明、接口、启动和升级文档。
- 下载规格书、Rockchip TRM、芯片数据手册、上游 U-Boot/Linux 启动与设备树文档。
- 保存官方文档原稿、图片、下载入口、文件清单和校验信息。
- 将资料导航整理到 [AIBOX-3588S-资料索引.md](AIBOX-3588S-资料索引.md)。

离线资料位于 [firefly-aibox-3588s/](firefly-aibox-3588s/)。最初整理约 67 个文件、147 MiB；后续又加入固件、原厂系统采集和分析文件，该数字不是当前整个目录的总量。

注意到一个硬件资料边界：核心板开发文档中的其他底板接口，不能直接当作 AIBOX 盒子已经引出的接口；Rockchip TRM 也不能代替这台盒子的板级原理图。

## 2. 两个任务与最初的取舍

最初希望完成两件事：

1. 只插入 TF 卡，验证 TF 相对 eMMC 的启动优先级。
2. 进行 U-Boot 与 Kernel 移植学习。

用户明确要求：如果没有现成、可以直接用于第一项验证的镜像，就先不做第一项，转做第二项。

资料中提到的 Firefly SD 升级卡存在自动升级板载存储的用途，不能直接作为“只从 TF 启动、不会改写 eMMC”的实验镜像使用。因此没有制作升级卡，也没有向 TF 卡写入新的 Loader、SPL 或 U-Boot。

后来的内核实验使用的是另一种方式：**保留 eMMC 上原厂早期启动程序和 U-Boot，仅让原厂 U-Boot 读取 TF 卡上的内核文件。**这不等同于“整条启动链都从 TF 卡运行”。

## 3. 分析下载的厂商固件与 SDK 可用性

用户已下载固件：

```text
documents/AIBOX-3588S_Debian12-Xfce-r1275_v1.3.0g_260901.7z
```

对归档做了完整性检查，`7z t` 通过。归档包含统一固件镜像及 Linux、macOS、Windows 烧录工具，但不包含完整 SDK 源码。

固件归档的 SHA-256：

```text
fb6edf565a1988849df7a2f5ffa43584a85cecbe4cc6c60ee5065cfc8d10a65c
```

从固件头部和嵌套镜像识别到 RKFW、Loader、U-Boot、ATF/OP-TEE 等信息，并提取了一份 U-Boot 控制设备树，保存到：

```text
documents/firefly-aibox-3588s/firmware-analysis/
```

其中 `/chosen/u-boot,spl-boot-order` 配置为 SDMMC、eMMC、SPI flash@0、SPI flash@1。这是**下载固件中 SPL 的配置线索**，既不是 BootROM 的执行日志，也不能直接代表盒子当前运行固件的配置。

当时没有取得完整 Firefly SDK，转而使用公开 Rockchip 内核源码，并从盒子提取真实板级配置作为适配依据。没有把公开 BSP 称为 Firefly 完整 SDK，也没有把“能编译”当作“已移植完成”。

## 4. 学习并梳理上电启动链

围绕“TF 卡会不会抢走 eMMC 启动”“没有 U-Boot 的 TF 卡会不会导致卡死”“DDR/SPL 能不能改”“BL31 是什么”等问题，逐阶段讨论了启动过程。

按本项目后续实机日志确认的结构，可以概括为：

```text
上电
  → SoC 内 BootROM
  → DDR 初始化代码及 U-Boot SPL 相关加载流程
  → BL31（TF-A）与可选 BL32（OP-TEE）初始化
  → U-Boot proper（BL33）
  → Linux 内核
  → initramfs 中的 /init
  → 用户空间程序
```

各阶段的职责与边界：

| 阶段 | 本次学习中的理解 |
| --- | --- |
| BootROM | 芯片固化代码，寻找并加载符合要求的早期启动内容；不是可重新编译的普通板级源码 |
| DDR 初始化 | 训练并初始化 DRAM，使后续大程序可以在内存中运行；本次沿用厂商二进制 |
| SPL | 体积较小的早期 U-Boot 程序，按配置寻找、加载后续固件 |
| BL31 | EL3 固件，提供安全监控、PSCI 等运行时服务，不是 Linux 内核 |
| BL32 | 本机使用 OP-TEE，属于安全世界软件 |
| U-Boot proper | 提供命令行、存储访问、文件加载、DTB 和启动参数准备，最终启动 Linux |
| Linux | 初始化内核与驱动，解包 initramfs，执行初始用户空间程序 |

重点澄清了三个不同的“顺序”：BootROM 寻找早期程序的顺序、SPL 寻找后续固件的顺序、U-Boot 寻找内核启动配置的顺序。不能把某一阶段的配置用于证明另一阶段的行为。

也澄清了 miniloader 与 SPL 方案的区别。学习目标偏向可编译、可修改的 SPL/U-Boot 路径，但本次尚未替换任何原厂早期程序。

详细分析已保存到 [AIBOX-3588S-启动流程分析.md](AIBOX-3588S-启动流程分析.md)。

## 5. 先做 Kernel，保留原厂 U-Boot

决定先建立 Linux 移植实验环境：保留原厂启动链，编译新内核和板级 DTB，通过串口手动启动。

“保留原厂 U-Boot”的具体含义是：

- 上电后仍由原厂 DDR/SPL、BL31、OP-TEE 和 U-Boot 启动。
- 新内核、DTB、initramfs 是 TF 卡上的普通文件。
- 在原厂 U-Boot 命令行中执行 `load` 和启动命令。
- 不执行 `saveenv`，不覆盖原厂默认启动配置。

U-Boot 在 eMMC、内核在 TF 卡并不矛盾：U-Boot 可以访问多个存储设备，后续程序不必位于它自身所在介质。

## 6. 从盒子采集原厂运行基线

用户在原厂系统采集信息，提供：

```text
documents/aibox-baseline.tar.gz
```

解析后保存到：

```text
documents/firefly-aibox-3588s/baseline/2026-11-24/
```

采集内容包括运行系统信息、内核配置、`dmesg`、运行 DTB。对 DTB 反编译得到 DTS，保留分析结果和反编译警告。

确认的原厂基线：

| 项目 | 结果 |
| --- | --- |
| 板型 | Firefly AIBOX-3588S |
| 系统 | Debian 12，AArch64 |
| 内核 | Linux 6.1.118，构建号 #188 |
| 厂商内核提交标记 | `929cba5052e9` |
| SDK 标记 | `rk3588_linux6.1_release_20250701_v1.3.0a` |
| 编译器 | Arm GCC 10.3.1，20210621 |
| 内核串口 | `ttyFIQ0`，UART MMIO 地址 `0xfeb50000` |
| eMMC 控制器 | `/mmc@fe2e0000` |
| SDMMC 控制器 | `/mmc@fe2c0000` |
| 网口 | GMAC `fe1c0000`，RTL8211F PHY，`rgmii-rxid`，TX delay `0x42` |

原厂 eMMC 约 29.1 GiB，包含 uboot、misc、boot、recovery、backup、rootfs、userdata 等分区。原厂系统使用 rootfs 与 userdata 的 overlayroot 流程；初期计划不复刻整个 Debian 启动环境，而先建立独立内存系统。

采集文本中包含 NUL 分隔内容，保留原件，同时生成便于阅读的版本。没有因直接查看文本不便而丢弃原始数据。

## 7. 采集 /boot，恢复原始板级源码

用户随后提供：

```text
documents/aibox-boot.tar.gz
```

确认原厂 `/boot/extlinux/extlinux.conf`：

```text
label rk-kernel.dtb linux-6.1.118
    kernel /Image-6.1.118
    fdt /rk-kernel.dtb
    initrd /initrd-6.1.118
```

其中 `rk-kernel.dtb` 指向默认 PCIe 版 AIBOX DTB，另外还包含 SATA 版本。归档中也有 Image、内核配置、System.map、模块和 headers 安装包。

关键发现：`linux-headers-6.1-arm64_arm64.deb` 中不仅有头文件，还保留了板级 DTS/DTSI 及相关依赖源码。因此从中恢复了 26 个文件，保存到：

```text
code/board-support/aibox-3588s/vendor-dts/
```

这解释了 `code/board-support/aibox-3588s` 的来源：**板级原始文件来自用户采集的原厂 headers 包；README、来源清单、脚本和分析报告由本次工作整理生成。它不是凭空编写的完整 Firefly SDK。**

使用 GCC 预处理器和 dtc 1.7.2 重建后，两份 DTB 与原厂文件逐字节一致，建立了可信的原厂设备树基线。

| 原厂 DTB | SHA-256 |
| --- | --- |
| 默认 PCIe | `614e12209f855ebee19e10ef588faadaa10a2b9b6749a0f12cb3c81e6456c507` |
| SATA | `709901bf17a0956bd935429c08d48a8b3fd8dedfe80170cdb7bef3178e63cf59` |

原厂 initrd 的文件头不是直接可识别的 gzip/cpio，格式当时没有确定。因此没有直接复用原厂 initrd，也没有声称它已被证明加密。新内核的外部模块同样不能直接使用原厂 6.1.118 的版本。

## 8. 集成公开 Rockchip Linux 内核

用户将内核克隆到 `code/kernel`。实际采用的公开源码基线：

```text
仓库：rockchip-linux/kernel
分支：develop-6.1
提交：77168c8d5ab82399f65a80e9f807b50ba37cf483
版本：6.1.172
```

与原厂 6.1.118 不同，这次属于将原厂板级配置适配到较新公开 BSP，而不是逐字节复刻原厂内核。

集成了 5 个板级 DTS/DTSI：

```text
rk3588-firefly-aibox-3588s.dts
rk3588-firefly-aibox-3588s-sata.dts
rk3588-firefly-aibox-3588s.dtsi
rk3588-firefly-common.dtsi
rk3588-firefly-rk806-single.dtsi
```

在 Rockchip DTS Makefile 中加入两个 DTB 目标。公开内核的 SoC DTSI 和 binding 头文件保留其自身版本，没有整体覆盖成旧厂商文件。

遇到的适配差异之一是 HDMI PHY 节点引用变化，将旧的 `hdptxphy_hdmi0` 等引用适配到公开内核的 `hdptxphy0` 等节点。

初次集成补丁位于：

```text
code/board-support/aibox-3588s/patches/aibox-rockchip-6.1.172.patch
```

该补丁是第一轮集成快照；后面用户手工追加的 PMIC 修复不应默认认为已回写到这个历史补丁中。

## 9. 准备工具链并迁移内核配置

最初尝试通过 apt 安装交叉编译器和 dtc，因本机 sudo 身份验证未完成而没有成功。随后采用 Arm 官方可解压工具链，不依赖系统安装：

```text
code/toolchains/gcc-arm-10.3-2021.07-x86_64-aarch64-none-linux-gnu/
```

GCC 版本与原厂同为 10.3.1。工具链下载来源和本地校验值记录在 `code/toolchains/source.json`。其中哈希是本地记录，不等于已与发布方校验文件交叉验证。

以原厂内核配置作为种子，迁移到新内核：

1. 将原厂配置复制为输出目录中的 `.config`。
2. 设置 `CONFIG_LOCALVERSION="-aibox-lab"`。
3. 关闭 `LOCALVERSION_AUTO`，使测试版本名稳定。
4. 执行 `olddefconfig`，让新版本 Kconfig 补齐、更新配置。
5. 检查 MMC、ext4、initrd/gzip、串口、网络等必要功能为内建。

配置迁移报告记录了 95 项变化。公开源码中缺少部分 Firefly 定制驱动配置，例如特定网卡、触摸屏、传感器、GPIO 和看门狗等；没有通过伪造配置符号把不存在的驱动“配置回来”。

## 10. 第一轮编译与用户手工复现

第一轮完整构建输出位于 `output/aibox-3588s/`，生成 Image、默认 PCIe/SATA DTB 和 168 个模块，完成模块 strip、depmod、vermagic 检查及产物校验。

随后用户要求亲自理解并执行编译流程，使用独立输出目录：

```text
output/aibox-practice/
```

手工流程的核心命令如下；这些是构建步骤记录，已经执行过的输出目录不需要无故重新初始化：

```bash
cd /home/celestee/prj/myboard
export CROSS_COMPILE="$PWD/code/toolchains/gcc-arm-10.3-2021.07-x86_64-aarch64-none-linux-gnu/bin/aarch64-none-linux-gnu-"

# .config 已从原厂配置复制并设置测试版本后，迁移配置。
make -C code/kernel O="$PWD/output/aibox-practice" \
  ARCH=arm64 CROSS_COMPILE="$CROSS_COMPILE" olddefconfig

# 编译内核、模块及两份设备树。
make -C code/kernel O="$PWD/output/aibox-practice" \
  ARCH=arm64 CROSS_COMPILE="$CROSS_COMPILE" -j10 \
  Image modules \
  rockchip/rk3588-firefly-aibox-3588s.dtb \
  rockchip/rk3588-firefly-aibox-3588s-sata.dtb

# 将模块安装到主机上的暂存根目录，而不是安装进开发主机系统。
make -C code/kernel O="$PWD/output/aibox-practice" \
  ARCH=arm64 CROSS_COMPILE="$CROSS_COMPILE" \
  INSTALL_MOD_PATH="$PWD/output/aibox-practice/staging" \
  INSTALL_MOD_STRIP=1 modules_install
```

解释过模块暂存目录的作用：`modules` 生成编译产物，`modules_install` 生成供目标根文件系统使用的 `lib/modules/<版本>/` 布局。暂存目录完全可以位于 build/output 目录下，不要求放在项目外面。

用户手工构建的版本为 `6.1.172-aibox-lab`，Image 大小为 43,121,152 字节。主机第一轮与用户练习构建的 Image 哈希可以不同，不应混为同一个二进制。

## 11. 串口接入与停止 U-Boot 自动启动

用户接上串口，使用 picocom 保存日志。实际可读串口参数为 115200、无流控，示例：

```bash
picocom -b 115200 --flow n \
  --logfile documents/picocom-boot-115200.log /dev/ttyUSB0
```

设备路径应以开发主机实际枚举结果为准。退出 picocom 使用 `Ctrl+A`，然后 `Ctrl+X`；这只退出终端程序，不会让盒子关机。

最初看不到倒计时、按空格无效。完整日志给出了原因：

```text
Hit key to stop autoboot('CTRL+C'):  0
```

因此改为上电早期连续发送 Ctrl+C，成功进入 `=>`。

实机串口确认：LPDDR5 16 GiB、DDR 固件 v1.19；SPL/U-Boot 2017.09、提交 `cfe2a22b3e`；BL31 固件 v1.51；OP-TEE 3.13.0、固件 v1.20。

虽然环境变量中 `baudrate=1500000`，本次实际串口在 115200 可读，没有仅根据环境变量去切换已经正常的连接。

另一个操作问题：`bootdelay`、`bootcmd`、`boot_targets` 是环境变量名，不是独立命令。查看用 `printenv`，执行某个包含命令的环境变量通常用 `run`，例如 `run bootcmd` 会真正继续启动。

## 12. 实机确认存储编号与 TF 卡状态

U-Boot 输出：

```text
mmc@fe2c0000: 1
mmc@fe2e0000: 0 (eMMC)
```

由此确认本机 U-Boot 的 `mmc 1` 为 TF 卡，`mmc 0` 为 eMMC。

执行只读检查：

```text
mmc dev 1
mmc rescan
mmc info
part list mmc 1
ls mmc 1:1 /
```

TF 卡为约 29.3 GiB SDHC，DOS 分区表，第一个分区类型 `0c`（FAT32），初始目录为空。没有重新格式化、重新分区或向原始扇区写入启动程序。

U-Boot 的 `boot_targets` 中 `mmc1` 排在 `mmc0` 前，是 U-Boot 后期查找启动配置的顺序，不是 BootROM 顺序。

后续带 TF 卡重启的日志还观察到：SPL 尝试 MMC2 时报告无有效 GPT/FIT，之后继续尝试 MMC1 并加载后续固件。这证明**本次这种普通 FAT32 TF 卡没有让当前 SPL 卡死，而是出现了回退**；SPL 的 MMC 编号不能未经核对直接等同于 U-Boot 命令行编号，更不能用此日志推出完整 BootROM 顺序。

## 13. 构建静态 BusyBox 和最小 initramfs

为隔离原厂 Debian、overlayroot 和旧 initrd 的影响，制作只在内存中运行的最小用户空间。

使用 BusyBox 1.36.1，源码位于 `code/busybox-1.36.1/`，输出位于 `output/busybox/`。设置静态链接，使用 ARM64 交叉工具链构建。

用户看到如下链接输出：

```text
Static linking against glibc, can't use --gc-sections
Final link with: m resolv
```

这不是构建失败。`file output/busybox/busybox` 确认为 AArch64、静态链接的可执行程序。主机通过 qemu-aarch64 检查必需 applet 和 `/init` 语法。

最小系统源文件：

```text
code/board-support/aibox-3588s/initramfs/init
code/board-support/aibox-3588s/initramfs/initramfs.list
```

`/init` 的职责：

- 挂载 proc、sysfs、devtmpfs、devpts、tmpfs。
- 打印内核版本和命令行，输出专用成功标记。
- 启动串口交互 shell。
- shell 退出后重新启动，保持 PID 1 存活。
- 不自动挂载 eMMC 或 TF 卡上的文件系统。

通过 `gen_init_cpio` 的清单描述设备节点、目录、文件权限和命令链接，无需在开发主机执行 sudo mknod。

打包命令：

```bash
cd /home/celestee/prj/myboard
export BUSYBOX_BINARY="$PWD/output/busybox/busybox"
export INIT_SOURCE="$PWD/code/board-support/aibox-3588s/initramfs/init"
mkdir -p output/initramfs
set -o pipefail
output/aibox-practice/usr/gen_init_cpio \
  code/board-support/aibox-3588s/initramfs/initramfs.list \
  | gzip -n -9 > output/initramfs/initramfs-aibox-lab.cpio.gz

gzip -t output/initramfs/initramfs-aibox-lab.cpio.gz
gzip -dc output/initramfs/initramfs-aibox-lab.cpio.gz | cpio -it
```

归档最终为 1,115,822 字节，包含静态 BusyBox 和 `/init`，没有部署外部内核模块。本轮必要功能采用内建驱动。

## 14. 将三个文件复制到 TF 卡

TF 卡第一个 FAT32 分区根目录中放入：

| TF 文件名 | 主机来源 |
| --- | --- |
| `Image` | `output/aibox-practice/arch/arm64/boot/Image` |
| `rk3588-firefly-aibox-3588s.dtb` | `output/aibox-practice/arch/arm64/boot/dts/rockchip/rk3588-firefly-aibox-3588s.dtb` |
| `initramfs-aibox-lab.cpio.gz` | `output/initramfs/initramfs-aibox-lab.cpio.gz` |

复制完成后同步并安全卸载。没有复制 U-Boot，也没有把三个普通文件写成整卡镜像。

首次 U-Boot 文件列表确认大小：Image 43,121,152 字节、DTB 259,080 字节、initramfs 1,115,822 字节。PMIC 修复后 DTB 内容发生变化，不应再以旧 DTB 哈希校验新文件。

## 15. 首次手动启动：新内核运行，但 initramfs 失败并回退到 eMMC

U-Boot 内存地址：

```text
kernel_addr_r=0x00400000
fdt_addr_r=0x08300000
ramdisk_addr_r=0x0a200000
```

首先加载三个文件，并在加载 initramfs 后保存大小：

```text
load mmc 1:1 ${kernel_addr_r} /Image
load mmc 1:1 ${fdt_addr_r} /rk3588-firefly-aibox-3588s.dtb
load mmc 1:1 ${ramdisk_addr_r} /initramfs-aibox-lab.cpio.gz
setenv ramdisk_size ${filesize}
```

`filesize` 会在每次加载后变化，因此保存大小必须紧接对应文件的加载。

首次设置 `rdinit=/init` 等参数后执行了以下历史失败命令：

```text
booti ${kernel_addr_r} ${ramdisk_addr_r}:${ramdisk_size} ${fdt_addr_r}
```

`booti` 是 U-Boot 启动 ARM64 原始 Linux Image 的命令；`load` 负责读文件，`booti` 负责准备并跳转，initramfs 的解包和 `/init` 的执行由 Linux 完成。

日志首先证明新内核已启动：

```text
Linux version 6.1.172-aibox-lab
Machine model: Firefly AIBOX-3588S
SMP: Total of 8 processors activated.
```

随后失败：

```text
rootfs image is not initramfs (invalid magic at start of compressed archive)
RAMDISK: Couldn't find valid RAM disk image starting at 0.
```

内核最终收到的参数中还出现 `rw rootwait root=PARTUUID=614e0000-0000` 等内容。虽然 U-Boot 环境已设置新 bootargs，实际交给内核的命令行仍被补充了原有根设备信息；具体合并位置未完全定位。

因此 initramfs 失败后，新内核继续挂载了 eMMC 的 rootfs：

```text
EXT4-fs (mmcblk0p6): mounted filesystem ...
VFS: Mounted root (ext4 filesystem) on device 179:6.
Run /sbin/init as init process
```

这次进入的是**自编 6.1.172 内核 + 原厂 Debian 用户空间**，不是 BusyBox 最小系统。日志还明确显示 rootfs 被扩展：

```text
EXT4-fs (mmcblk0p6): resizing filesystem from 990464 to 1310720 blocks
EXT4-fs (mmcblk0p6): resized filesystem to 1310720
```

这是实际发生的 eMMC 写入，必须保留在记录中。此前“没有 saveenv/刷机”的做法并没有防止失败后的 Debian 服务写入根分区；最初给出的启动参数没有充分隔离回退路径。

随后日志出现有序关停和重新启动，第二轮启动恢复原厂 6.1.118，用户执行 `uname -a` 确认了这一点。现有记录不能仅凭重启日志确定是谁触发了重启，也没有证据认定原厂根文件系统损坏。

## 16. 分层排查 initramfs 文件头异常

### 16.1 验证主机文件与 U-Boot 加载结果

主机检查：gzip 文件有效，内核配置启用了 `CONFIG_BLK_DEV_INITRD=y`、`CONFIG_RD_GZIP=y`。

在 U-Boot 重新加载 initramfs 并查看：

```text
printenv ramdisk_addr_r ramdisk_size
md.b ${ramdisk_addr_r} 20
```

实际结果：

```text
ramdisk_addr_r=0x0a200000
ramdisk_size=0x1106ae
0a200000: 1f 8b 08 00 00 00 00 00 02 03 dc 5a 7b 74 14 65
```

`1f 8b` 是正确的 gzip 文件头。重新加载 Image、DTB 后再次查看，这个文件头仍然正确，排除了“加载另外两个文件立即覆盖了 initramfs 开头”的现象。

### 16.2 检查 DTB 和 U-Boot 命令能力

执行：

```text
fdt addr ${fdt_addr_r}
fdt print /chosen
help bootm
```

新 DTB 的 `/chosen` 有原有 bootargs，但没有预先写入的旧 `linux,initrd-start/end`。`bootm` 支持分阶段子命令，但它与直接启动原始 Image 的 `booti` 不是任意可互换的命令，因此没有直接用 `bootm start` 去启动原始 Image。

### 16.3 禁用 eMMC，增加内核诊断输出

在内存中的 DTB 禁用 eMMC：

```text
fdt resize 1000
fdt set /mmc@fe2e0000 status disabled
```

通过 `dyndbg="file lib/decompress.c +p"` 等参数启用诊断。设备树早期解析发生得更早，本轮未得到预想的全部早期地址调试行，不能把没有打印等同于没有传递地址。

继续使用 ramdisk 参数启动时，关键日志变成：

```text
Compressed data magic: 0x3d 0x8f
rootfs image is not initramfs (invalid magic ...)
Waiting for root device PARTUUID=614e0000-0000...
```

由此确认：U-Boot 手动查看时是 `1f 8b`，Linux 解包时却读到 `3d 8f`。后者与此前采集的原厂 initrd 文件头一致，是线索，但不是已证明的加密、覆盖或缓存故障原因。

禁用 eMMC 生效，没有再次挂载原厂 rootfs。此后实验保留该隔离措施。

## 17. 对照试验成功：由 DTB 指定 initramfs

改用以下方式：

1. 仍从 TF 卡加载同一份内核和 initramfs。
2. 禁用 eMMC。
3. 手动把 initramfs 起止地址写入 DTB。
4. 给这段内存添加保留项。
5. `booti` 的第二个参数使用 `-`，不通过命令参数提供 ramdisk。

本次归档的地址计算：

```text
开始地址：0x0a200000
文件大小：0x001106ae（1115822 字节）
结束地址：0x0a3106ae（不包含该地址）
```

关键命令：

```text
fdt set /chosen linux,initrd-start <0x0 0x0a200000>
fdt set /chosen linux,initrd-end <0x0 0x0a3106ae>
fdt rsvmem add 0x0a200000 0x1106ae
booti ${kernel_addr_r} - ${fdt_addr_r}
```

成功日志：

```text
Compressed data magic: 0x1f 0x8b
Run /init as init process
=== AIBOX kernel test: initramfs /init reached ===
Linux localhost 6.1.172-aibox-lab ... aarch64 GNU/Linux
~ #
```

用户可以执行 `ls` 和 `uname -a`，确认进入自己的 BusyBox 系统。

**结论边界：**这套组合方案实机可用，失败与成功路径的差异已缩小到 ramdisk 传递/准备及内存保留相关行为。试验同时改变了参数传递和内存保留项，尚不能据此唯一定位到某一行 U-Boot 代码，也不能断言为解密逻辑。原厂精确版本的处理逻辑仍待进一步分析。

## 18. 最小系统状态验证

执行并得到：

```text
/proc/mounts：rootfs、proc、sysfs、devtmpfs、devpts、tmpfs
/proc/partitions：只有 ram0
/sys/devices/system/cpu/online：0-7
free -h：总内存 15.6G，已用约 58.1M
/sys/class/net：eth0、lo
```

说明：

- 用户空间运行在内存中，没有挂载 eMMC 或 TF 文件系统。
- 8 个核心已上线。
- 16 GiB 机器扣除保留区域后的内存容量合理。
- 网卡设备已创建，但当时尚未验证通信。
- eMMC 主动禁用；TF 尚未完成内核侧初始化。

这时实现了“最小启动闭环”，尚不是所有外设、休眠、关机、显示或性能验证通过。

## 19. 修复 PMIC 引脚冲突并重编 DTB

启动日志还有一个明确错误：

```text
pin gpio0-17 already requested by vcc5v0-usb30-host1-regulator;
cannot claim for spi2.0
rk806 spi2.0: Error applying setting, reverse things back
```

对应的是 `GPIO0_PC1`：USB 电源使能使用它，通用 PMIC 引脚组也把它配置为休眠功能。RK806 无法应用默认引脚配置，影响依赖其稳压器的设备初始化。

检查发现原厂 DTS 同样有重叠定义。因此“原厂文件可以重建出相同 DTB”并不能保证迁移到新内核后仍能正常工作；本次未完整定位原厂与新内核驱动行为差异。

用户在以下板级文件末尾、已有节点闭合之后追加覆盖：

```text
code/kernel/arch/arm64/boot/dts/rockchip/rk3588-firefly-aibox-3588s.dtsi
```

```dts
/*
 * GPIO0_PC1 controls the USB power regulator on this board.
 * Exclude it from the generic PMIC sleep pin group.
 */
&pmic_pins {
    rockchip,pins =
        <0 RK_PA7 RK_FUNC_GPIO &pcfg_pull_up>,
        <0 RK_PA2 1 &pcfg_pull_none>,
        <0 RK_PA3 1 &pcfg_pull_none>,
        <0 RK_PC2 1 &pcfg_pull_none>,
        <0 RK_PC3 1 &pcfg_pull_none>,
        <0 RK_PD6 1 &pcfg_pull_none>;
};
```

这次只从 PMIC 组移除 PC1，保留其他引脚，不改 USB 电源引脚。将差异放在板级 DTSI，避免修改所有板子共用的 SoC 定义。休眠引脚是否全部符合原理图、其他外设是否还存在重叠，仍需后续审计。

同时解释了 DTS/DTSI 的关系：DTS 是具体板型编译入口，DTSI 是被包含的公共片段；修改 DTSI 后编译对应 DTS，结果进入 DTB。默认 PCIe 与 SATA 版本都包含这个板级片段，但本轮只重编并验证了默认版本。

用户执行：

```bash
make -C code/kernel \
  O="$PWD/output/aibox-practice" \
  ARCH=arm64 \
  CROSS_COMPILE="$CROSS_COMPILE" \
  rockchip/rk3588-firefly-aibox-3588s.dtb
```

出现 `DTC ... rk3588-firefly-aibox-3588s.dtb` 并正常退出。只替换 TF 卡上的 DTB，Image 和 initramfs 不变。

### 当前已验证的完整启动命令

以下是本轮最终实际使用的默认 PCIe 版启动方式。必须从重新加载的 DTB 开始执行，避免在同一份内存 DTB 上重复叠加保留项。

```text
mmc dev 1
mmc rescan
load mmc 1:1 ${kernel_addr_r} /Image
load mmc 1:1 ${fdt_addr_r} /rk3588-firefly-aibox-3588s.dtb
load mmc 1:1 ${ramdisk_addr_r} /initramfs-aibox-lab.cpio.gz
setenv ramdisk_size ${filesize}
printenv kernel_addr_r fdt_addr_r ramdisk_addr_r ramdisk_size

fdt addr ${fdt_addr_r}
fdt resize 1000
fdt set /mmc@fe2e0000 status disabled
fdt set /chosen linux,initrd-start <0x0 0x0a200000>
fdt set /chosen linux,initrd-end <0x0 0x0a3106ae>
fdt rsvmem add 0x0a200000 0x1106ae

setenv bootargs 'earlycon=uart8250,mmio32,0xfeb50000 console=ttyFIQ0 irqchip.gicv3_pseudo_nmi=0 rdinit=/init'
booti ${kernel_addr_r} - ${fdt_addr_r}
```

使用前提：`kernel_addr_r=0x00400000`、`fdt_addr_r=0x08300000`、`ramdisk_addr_r=0x0a200000`、`ramdisk_size=0x1106ae`。initramfs 重新打包后，必须按新大小计算结束地址和保留范围，不能照抄旧常量。任一加载或 DTB 修改报错都不继续启动。

没有执行 `saveenv`，没有把这套命令安装为自动启动配置。断电后内存修改消失；TF 卡文件和电脑源码仍保留。

### 上板结果

```text
rk806 spi2.0: chip id: RK806,ver:0x2, 0x1
mmc1: new high speed SDHC card at address 0001
mmcblk1: mmc1:0001 asdfg 29.3 GiB
mmcblk1: p1
```

GPIO 占用错误消失，RK806 已识别，regulator 类出现一系列设备，TF 卡与分区恢复识别。

仍有 `shutdown-sequence missing`、`no sleep-setting state` 等日志，表示相关功能未配置/未验证；不能据此宣布关机、休眠或所有电源管理功能完成。

## 20. 在自编内核中读取 TF 卡文件系统

进入 BusyBox 后执行：

```sh
mkdir -p /mnt/tf
mount -t vfat -o ro /dev/mmcblk1p1 /mnt/tf
ls /mnt/tf/
```

看到 Image、DTB、initramfs，以及卡上已有的 `System Volume Information` 目录。

日志提示：

```text
utf8 is not a recommended IO charset for FAT filesystems,
filesystem will be case sensitive!
```

这没有阻止本次挂载和目录读取。当前结论是 FAT32 只读挂载及目录读取成功，没有进行 TF 写入、长时间读写或吞吐量测试。

验证后执行 `umount /mnt/tf`。

## 21. 网口验证：从 NO-CARRIER 到千兆链路

执行：

```sh
ip link set eth0 up
ip link show eth0
```

驱动成功绑定 RTL8211F，但初始显示 `NO-CARRIER`。接入网线后出现：

```text
eth0: Link is Up - 1Gbps/Full - flow control rx/tx
```

进一步检查：

```text
/sys/class/net/eth0/carrier = 1
eth0 标志包含 UP、LOWER_UP
```

这确认千兆全双工物理链路建立，但不等于实际吞吐率达到 1 Gbps。

## 22. 创建临时 DHCP 脚本并取得地址

最小 initramfs 中只为部分 BusyBox applet 建立了命令链接。DHCP、ifconfig、ping 等功能实际已编译进 BusyBox，因此用 `/bin/busybox <applet>` 调用，不需要重新编译 BusyBox。

最小系统缺少 DHCP 配置脚本，用户在盒子内存中创建：

```sh
cat > /tmp/dhcp.sh <<'EOF'
#!/bin/sh
case "$1" in
  deconfig)
    /bin/busybox ifconfig "$interface" 0.0.0.0
    ;;
  bound|renew)
    /bin/busybox ifconfig "$interface" "$ip" netmask "$subnet"
    gateway="${router%% *}"
    if [ -n "$gateway" ]; then
      ip route replace default via "$gateway" dev "$interface"
    fi
    echo "IP=$ip MASK=$subnet GATEWAY=$gateway"
    ;;
esac
EOF
/bin/busybox chmod +x /tmp/dhcp.sh
/bin/busybox udhcpc -i eth0 -s /tmp/dhcp.sh -n -q
```

实际输出：

```text
lease of 192.168.137.25 obtained from 192.168.137.1
lease time 604800
IP=192.168.137.25 MASK=255.255.255.0 GATEWAY=192.168.137.1
```

地址和路由确认：

```text
eth0: 192.168.137.25/24
default via 192.168.137.1 dev eth0
192.168.137.0/24 dev eth0 scope link src 192.168.137.25
```

说明 DHCP 报文可以双向通信、地址和默认路由已配置。`-q` 使客户端取得地址后退出，这个临时实验没有建立常驻续租服务；脚本也没有配置 DNS。

## 23. 网络故障分层：局域网正常，外网未通

依次观察到：

| 测试 | 实际结果 |
| --- | --- |
| 盒子 ping `192.168.137.1` | 未收到回复 |
| 盒子 ping `baidu.com` | `bad address` |
| Windows 主机 ping 盒子 `192.168.137.25` | 用户确认可以 ping 通 |
| 盒子 ping `1.1.1.1` | 未收到回复 |
| Windows 主机 ping `1.1.1.1` | 用户确认可以 ping 通 |
| 用户关闭 Windows 防火墙后重试 | 仍然不通 |

由这些结果得到的结论：

1. PHY、链路、DHCP，以及主机和盒子间的 ICMP 请求/响应已验证。局域网小包双向通信成立。
2. 盒子发起的外网 ICMP 尚未打通，不能等同于已经定位到驱动故障。
3. 临时 DHCP 脚本没有写 `/etc/resolv.conf`，`bad address` 的现象符合缺少 DNS 的情况，但尚未通过完整 DNS 配置试验确认全部解析链路。
4. DNS 无法解释直接 ping `1.1.1.1` 不通，必须单独检查 IP 转发路径。
5. 主机自己能访问外网，不代表 Windows 已经为盒子正确开启共享转发和 NAT；反过来，仅凭现有结果也不能把 NAT 故障作为最终定论。

用户尝试关闭防火墙仍不通之后，已建议恢复防火墙，不继续靠关闭整个防火墙排查。当前主机防火墙是否已经恢复，尚无用户确认。

### 当前停留的排查点

最后建议在 Windows 管理员 PowerShell 执行只读检查：

```powershell
Get-NetAdapter | Format-Table Name, InterfaceDescription, Status
Get-Service SharedAccess
Get-NetIPConfiguration
```

在盒子执行：

```sh
ip route
ip neigh show dev eth0
```

并确认 Windows 实际上网接口、共享到哪张以太网卡，以及是否启用了 VPN。这些输出尚未收到，当前外网转发问题未解决。

`192.168.137.0/24` 与 Windows 常见共享网段相符，但不能用网段本身代替对共享配置的检查。下一步应核对共享服务、上游/下游接口、邻居解析，必要时通过主机抓包区分报文是否进入主机、是否转发、是否获得外部回复。

## 24. 当前成果、限制与后续工作

### 已完成并有实机证据

- 建立资料库、原厂系统与启动基线。
- 从原厂 headers 包恢复可重建原厂 DTB 的板级源码。
- 将板级配置集成到公开 Rockchip 6.1.172 内核，完成主机编译。
- 用户亲自复现内核、模块、设备树和 BusyBox 构建流程。
- 使用原厂 U-Boot 从 TF 卡普通文件启动自编内核。
- 通过 DTB 指定 initramfs 的方式进入自建 BusyBox shell。
- 8 核上线，内存容量符合预期。
- 修复 GPIO0_PC1 冲突，RK806 识别、TF 卡枚举和 FAT32 只读目录读取通过。
- 网口完成 RTL8211F 识别、千兆全双工协商、DHCP、主机到盒子的 ping 验证。

### 尚未完成或不能由当前结果证明

- 尚未移植、编译并上板验证自己的 SPL/U-Boot；所有实际启动仍依赖原厂早期程序。
- 未完整实测 BootROM 搜索顺序，没有向 TF 或 eMMC 写入自编 U-Boot。
- `booti` ramdisk 参数路径的精确异常原因未定位；目前有经过验证的绕过方案。
- Windows 共享外网 ICMP、DNS 和完整上网能力尚未验证通过。
- 未重新启用并验证自编内核中的 eMMC；首次失败曾意外启动 eMMC Debian 并发生文件系统扩展。
- HDMI、GPU、NPU、视频、音频、USB 全部端口、休眠、关机、看门狗等未做完整功能验证。
- SATA 版 DTB 虽初期编译过，但没有本轮 PMIC 修复后的 SATA 实机结果。
- 未部署新内核模块到板端，也未完成大规模网络收发、稳定性和性能测试。
- 尚未把成功启动命令和 DHCP 配置固化为自动化镜像/启动配置。

后续宜先保存本次已成功的日志与产物、补齐网络转发信息，再逐项验证其他外设。进入 U-Boot 移植阶段前，另行明确自编固件测试介质、早期串口、Loader/MaskRom 恢复路径和备份方式。

## 25. 文件导航与当前产物校验

| 内容 | 路径 |
| --- | --- |
| 资料导航 | [AIBOX-3588S-资料索引.md](AIBOX-3588S-资料索引.md) |
| 启动链分析 | [AIBOX-3588S-启动流程分析.md](AIBOX-3588S-启动流程分析.md) |
| 原厂采集与分析 | [baseline/2026-11-24/](firefly-aibox-3588s/baseline/2026-11-24/) |
| 原厂早期串口日志 | [picocom-boot-115200.log](picocom-boot-115200.log) |
| 板级源码来源说明 | [board-support README](../code/board-support/aibox-3588s/README.md) |
| 原厂 DTS 源文件快照 | [vendor-dts/](../code/board-support/aibox-3588s/vendor-dts/) |
| 实际内核源码 | [code/kernel/](../code/kernel/) |
| PMIC 修复位置 | [AIBOX 板级 DTSI](../code/kernel/arch/arm64/boot/dts/rockchip/rk3588-firefly-aibox-3588s.dtsi) |
| 初次构建报告 | [kernel-build-report.json](../code/board-support/aibox-3588s/kernel-build-report.json) |
| 最小系统源码及打包方法 | [initramfs README](../code/board-support/aibox-3588s/initramfs/README.md) |
| 用户练习构建目录 | [output/aibox-practice/](../output/aibox-practice/) |

整理本文时计算的当前主机产物 SHA-256：

```text
713e2e421ac5887c6874390c1abc111649f32ba79b5b2be5a4571ebcdfcbef99  output/aibox-practice/arch/arm64/boot/Image
35362113bfdaab7aa8121c5afa6d99a43409c72468cec859e60fb8fa824b710d  output/aibox-practice/arch/arm64/boot/dts/rockchip/rk3588-firefly-aibox-3588s.dtb
02f54268a361c341baf33db42b89dbdf1269a799f1beea033d7829bcccd61874  output/initramfs/initramfs-aibox-lab.cpio.gz
```

以上是当前主机文件的校验记录，TF 卡文件尚未通过读回哈希逐一比对。历史构建报告、旧补丁和 README 中的“尚未上板”等描述属于当时的快照，不能代替本文记录的后续实机结果。

后续测试输出多数由用户直接粘贴到对话，本次将关键证据整理入本文，并未将全部对话输出伪装为独立原始串口日志文件。
