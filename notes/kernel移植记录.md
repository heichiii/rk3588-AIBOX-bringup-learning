# 编译kernel

## 准备源码

fork and clone rk的linux kernel仓库。将仓库加入submodule.

本项目的 `code/kernel` 使用 Rockchip 维护的 `rockchip-linux/kernel` 仓库、`develop-6.1` 分支。当前移植基线是提交 `77168c8d5ab8`，版本号为 `6.1.172`。Git 历史中的 `b79032684247` 合入了官方 stable 的 `v6.1.172`，此后仍有 Rockchip 的驱动和设备树提交。Linux mainline 是由 Linus Torvalds 维护、接收新功能的主线，官方 `6.1.y` 则由 stable 维护者回移修复。对比厂商补丁时，用同版本的官方 `v6.1.172` 做基准。了解较新上游实现时，再选定一个主线发布版本查看。[Rockchip BSP 提交](https://github.com/rockchip-linux/kernel/commit/77168c8d5ab82399f65a80e9f807b50ba37cf483)、[Linux 发布与维护说明](https://kernel.org/releases.html)、[官方 6.1.172 变更记录](https://cdn.kernel.org/pub/linux/kernel/v6.x/ChangeLog-6.1.172)

| 对比项 | Rockchip `develop-6.1` | Linux mainline |
| --- | --- | --- |
| 维护范围 | 围绕 Rockchip SoC 和 SDK 维护板级支持包（BSP）。例如当前提交附近有 Rockchip SFC 的 SPI NAND 读取修复和 RK628 HDMI RX 修复。 | 由各子系统维护者审查并合入各平台改动。厂商提交进入主线后，才会随相应主线版本发布。 |
| 编译配置 | 提供 `arch/arm64/configs/rockchip_linux_defconfig` 和 `rk3588.config` 等片段。基础配置启用了 `CONFIG_FIQ_DEBUGGER` 和 `CONFIG_ROCKCHIP_RKNPU`，`rk3588.config` 启用了 `CONFIG_MALI_VALHALL`。 | ARM64 的通用 `defconfig` 同时覆盖多个 SoC，包含 `CONFIG_ARCH_ROCKCHIP`。迁移时按目标版本的 Kconfig 对照所需功能。[主线 v6.18 ARM64 defconfig](https://github.com/torvalds/linux/blob/v6.18/arch/arm64/configs/defconfig) |
| 设备树与串口 | Rockchip 的 `rk3588-linux.dtsi` 带有 `rockchip,fiq-debugger` 节点，启动参数可使用 `console=ttyFIQ0`，这也与 AIBOX 原厂日志一致。 | 主线已有 RK3588S 板级支持。例如 ROCK 5A 的板级 DTS 引用 `rk3588s.dtsi`，通过 `chosen/stdout-path` 选择 `serial2`，使用的是该板的串口配置。移植 AIBOX 时仍需按主线 binding 核对对应属性和驱动。[主线 ROCK 5A DTS](https://github.com/torvalds/linux/blob/master/arch/arm64/boot/dts/rockchip/rk3588s-rock-5a.dts) |
| GPU 和 NPU 驱动 | Mali Valhall 驱动位于 `drivers/gpu/arm/valhall/`，Rockchip NPU 驱动位于 `drivers/rknpu/`。 | 较新主线使用 DRM Panthor 支持 Mali CSF GPU，并提供 DRM Rocket 支持 RK3588 系列 NPU。两套驱动的 Kconfig 选项和用户空间接口需要分别核对。[主线 Panthor 文档](https://docs.kernel.org/gpu/panthor.html)、[主线 v6.18 Rocket Kconfig](https://github.com/torvalds/linux/blob/v6.18/drivers/accel/rocket/Kconfig) |
| 构建产物 | 除了标准的 `Image`、DTB 和模块目标，还提供 `<板名>.img` 目标，由 `scripts/mkimg` 生成 SDK 流程使用的 `boot.img`、`resource.img` 等。 | ARM64 Kbuild 提供 `Image`、`dtbs` 和模块等标准目标，启动介质上的文件布局由引导和部署流程决定。[ARM64 启动文档](https://docs.kernel.org/arch/arm64/booting.html) |

本轮用 Rockchip BSP 做编译基线，并从 AIBOX 原厂归档取得板级设备树和内核配置。盒子原厂运行的是 Firefly 的 `6.1.118`，本项目编译的是 `develop-6.1` 的 `6.1.172`，板级文件和配置需要按目标源码核对。

## 准备config

### `.config` 的作用

`.config` 是 Kconfig 解析后供本次构建使用的完整配置。`CONFIG_XXX=y` 表示内建，`=m` 表示生成可加载模块，`# CONFIG_XXX is not set` 表示关闭。Kbuild 据此选择要编译的源码和功能。用 `O=` 指定独立构建目录时，`.config` 也保存在该目录中。[Linux Kconfig 文档](https://docs.kernel.org/6.1/kbuild/kconfig.html)、[Linux Kbuild 文档](https://docs.kernel.org/kbuild/kbuild.html)

### 本项目的配置来源

以 `baseline/baseline.tar.gz` 中的 `boot/config-6.1.118` 为起点。把原厂配置交给 `6.1.172` 的 `olddefconfig`，让新树按自己的依赖重新解析选项，并给新增选项采用默认值。用 `scripts/diffconfig` 检查消失、新增或变值的选项。

在主仓库根目录执行。首次生成时把 `original.config` 复制为 `.config`，再次复制会覆盖已有的 `.config`。

```bash
# 为 AIBOX 内核创建独立的配置和构建目录。
out="$PWD/output/kernel"
mkdir -p "$out"

# 提取原厂配置作为对照，并复制一份供 Kconfig 更新。
tar -xOzf baseline/baseline.tar.gz boot/config-6.1.118 > "$out/original.config"
cp "$out/original.config" "$out/.config"

# 按目标 ARM64 源码及交叉工具链重新解析配置。
make -C code/kernel O="$out" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- olddefconfig

# 对照原厂配置，查看消失、新增和变值的选项。
code/kernel/scripts/diffconfig "$out/original.config" "$out/.config"
```

### 配置工具

| 工具 | 用途 |
| --- | --- |
| `make defconfig`、`make <name>_defconfig` | 从架构默认配置或指定模板生成新的 `.config`。例如 `make rockchip_linux_defconfig` 加载 Rockchip 的模板。生成时会覆盖构建目录里已有的 `.config`。 |
| `make oldconfig`、`make olddefconfig` | 以现有 `.config` 为基础，按当前源码重新解析配置。`oldconfig` 逐项询问新增选项，`olddefconfig` 直接采用默认值，便于迁移和脚本执行。 |
| `make listnewconfig`、`make helpnewconfig` | 查看当前 `.config` 中缺少的新增选项。`helpnewconfig` 同时显示选项的帮助信息。 |
| `make config` | 逐项在终端回答配置问题，适合只提供基本终端的环境。 |
| `make menuconfig`、`make nconfig` | 用终端菜单查看和修改选项，二者都需要 ncurses 开发库。`menuconfig` 可按 `/` 搜索配置项并查看依赖。 |
| `make xconfig`、`make gconfig` | 图形界面配置工具，分别使用 Qt 和 GTK，适合有桌面环境的开发主机。 |
| `scripts/config` | 用脚本按名称修改指定的 `.config`。支持 `--enable`、`--disable`、`--module` 和 `--set-str` 等操作。修改后用 `olddefconfig` 解析依赖，并核对最终值。 |
| `scripts/kconfig/merge_config.sh` | 将多个配置片段叠加到基础配置上，适合维护板级功能增量。使用 `-m` 仅合并文本，随后需用 Kconfig 解析依赖。 |
| `scripts/diffconfig`、`make savedefconfig` | `diffconfig` 比较两份配置的符号和值。`savedefconfig` 将当前配置压缩为相对 Kconfig 默认值的最小模板，写到构建目录的 `defconfig`。 |
| `make allnoconfig`、`allyesconfig`、`allmodconfig`、`randconfig` | 分别生成尽量关闭、尽量内建、尽量模块化或随机的配置，常用于构建测试。`localmodconfig` 则按运行环境已加载的模块裁剪配置，直接在开发主机上执行可能裁掉 AIBOX 所需的驱动。 |

本项目已用 `olddefconfig` 和 `diffconfig` 迁移原厂配置。后续可用 `menuconfig` 按需调整，或用 `scripts/config` 记录可重复的改动。下面沿用前文设定的 `$out`，示例给自编内核加版本后缀，并确认修改已生效。[Linux Kconfig 工具文档](https://docs.kernel.org/6.1/kbuild/kconfig.html)

```bash
# 设置版本后缀，便于通过 uname -r 或串口日志识别自编内核。
code/kernel/scripts/config --file "$out/.config" --set-str LOCALVERSION '-aibox'

# 用目标内核的 Kconfig 重新解析配置。
make -C code/kernel O="$out" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- olddefconfig

# 查看 Kconfig 处理后保留的版本后缀。
code/kernel/scripts/config --file "$out/.config" --state LOCALVERSION
```

## 准备交叉编译工具链

开发主机是 Debian 13（`x86_64`），AIBOX 的目标架构是 AArch64。内核构建同时用两套工具。主机 `gcc` 编译 Kconfig、DTC 等构建期间在主机上运行的程序，`aarch64-linux-gnu-gcc` 和同前缀的 Binutils 生成盒子上运行的内核与模块。本机已安装 GCC 14.2.0、AArch64 Binutils 2.44 和 GNU Make 4.4.1。

### 安装依赖

如果换到一台新的 Debian 开发主机，可安装以下依赖。`build-essential` 提供主机编译器和 GNU Make，AArch64 工具链由 `gcc-aarch64-linux-gnu` 和 `binutils-aarch64-linux-gnu` 提供。`flex`、`bison` 用于生成解析器，`bc` 用于构建时的计算，`libssl-dev` 供证书和模块签名相关功能使用。[Linux 6.1 编译依赖](https://docs.kernel.org/6.1/process/changes.html)

```bash
# 更新 Debian 软件包索引。
sudo apt update

# 安装主机编译工具、AArch64 交叉工具链和常用的内核构建依赖。
sudo apt install build-essential gcc-aarch64-linux-gnu binutils-aarch64-linux-gnu \
  bc bison flex libssl-dev
```

按使用的配置工具和内核选项补充依赖。使用 `menuconfig` 或 `nconfig` 时安装 `libncurses-dev`，启用 `CONFIG_DEBUG_INFO_BTF=y` 时安装 `pahole`。[Linux 6.1 编译依赖](https://docs.kernel.org/6.1/process/changes.html)

### 验证工具链

```bash
# 查看交叉 GCC 的目标三元组，预期是 aarch64-linux-gnu。
aarch64-linux-gnu-gcc -dumpmachine

# 记录交叉编译器和链接器版本。
aarch64-linux-gnu-gcc --version
aarch64-linux-gnu-ld --version

# 创建临时目录，用一次最小编译检查目标文件格式。
toolchain_check=$(mktemp -d /tmp/aibox-toolchain.XXXXXX)
printf 'int aibox_toolchain_check(void) { return 0; }\n' | \
  aarch64-linux-gnu-gcc -x c -c -o "$toolchain_check/check.o" -

# 检查 ELF 头，预期 Class 为 ELF64，Machine 为 AArch64。
aarch64-linux-gnu-readelf -h "$toolchain_check/check.o"
```

### 在 Kbuild 中指定工具链

本项目生成配置、编译 `Image`、DTB 和模块时统一传入 `ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-`。`ARCH=arm64` 选择内核源码的 `arch/arm64`，`CROSS_COMPILE` 是工具名的前缀，末尾的 `-` 要保留。如果使用解压到独立目录的 SDK 工具链，也可以把 `CROSS_COMPILE` 设为包含目录的完整前缀。[Linux Kbuild 文档](https://docs.kernel.org/6.1/kbuild/kbuild.html#cross-compile)

## 编译

使用「准备config」中生成的 `output/kernel/.config`。第一轮先生成 ARM64 的未压缩内核 `Image`，供原厂 U-Boot 在后续上板时加载。板级 DTB 的构建放在下一章。

### 编译内核 Image

在主仓库根目录用 Bash 执行。源码目录为 `code/kernel`，`O=` 指向已有配置的构建目录。

```bash
# 指定构建目录，核对其中已有 AIBOX 的 .config。
out="$PWD/output/kernel"
ls -l "$out/.config"

(
  # 让 make 失败时整个管道返回非零状态，同时保留 tee 记录的日志。
  set -o pipefail

  # 确认配置存在，再按主机可用 CPU 数并行构建 Image。
  test -s "$out/.config" &&
    make -C code/kernel O="$out" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- \
      -j"$(nproc)" Image 2>&1 | tee "$out/build-image.log"
)
```

### 核对产物

| 产物 | 构建目录下的路径与用途 |
| --- | --- |
| `Image` | `arch/arm64/boot/Image`，后续复制到 TF 卡，由 U-Boot 加载。 |
| `vmlinux` | 内核链接生成的 ELF 文件，可用于符号分析和调试。 |
| `System.map` | 记录内核符号及其地址，可用于对照报错日志。 |
| `build-image.log` | 记录本轮编译输出。 |

```bash
# 确认 Image 可识别为 ARM64 内核镜像，vmlinux 为 AArch64 ELF。
file "$out/arch/arm64/boot/Image" "$out/vmlinux"

# 查看本轮内核的完整版本号，供上板后和串口日志、uname -r 对照。
make -s -C code/kernel O="$out" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- kernelrelease
```

### 按需编译模块

`Image` 包含配置为 `=y` 的功能。若后续测试会加载配置为 `=m` 的驱动，用相同的 `.config` 和工具链构建 `.ko` 文件，使它们与本轮内核匹配。

```bash
# 编译配置为模块的驱动，产物保留在同一构建目录。
make -C code/kernel O="$out" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- \
  -j"$(nproc)" modules
```



# 编译设备树

## 什么是设备树

设备树（Device Tree）是按节点组织的硬件描述。`.dts` 是板级源码入口，`.dtsi` 是可被多个板型复用的描述片段。构建时将它们编译成 `.dtb`，启动时由 U-Boot 把 DTB 传给 Linux。[Linux 设备树文档](https://docs.kernel.org/devicetree/usage-model.html)

## 为什么需要设备树

同一颗 RK3588S 可以用于多种板卡。SoC 层能描述芯片里有哪些控制器以及它们的寄存器、中断和时钟，板级设备树则说明这些控制器在具体板子上接到了哪里、由哪路电源供电、用了哪些 GPIO。Linux 根据节点的 `compatible` 匹配驱动，再由驱动读取相应的硬件参数。例如，TF 卡驱动除了需要识别 SDMMC 控制器，还要知道板上的信号电源和引脚配置。[Linux 设备树文档](https://docs.kernel.org/devicetree/usage-model.html)

## 我们当前已有的设备树文件

| 资料 | 来源与用途 |
| --- | --- |
| 原厂静态 DTB | `baseline/baseline.tar.gz` 中有 `boot/rk3588-firefly-aibox-3588s.dtb`（PCIe）和 `boot/rk3588-firefly-aibox-3588s-sata.dtb`（SATA）。原厂 `rk-kernel.dtb` 是指向 PCIe 版的符号链接。 |
| 原厂运行时 DTB | 同一归档的 `runtime/running.dtb`，采集自 `/sys/firmware/fdt`。它与静态 PCIe 版的板名及 `compatible` 一致，并包含本次启动的 `/memory` 和 initrd 地址。`/proc/device-tree/` 可按节点和属性查看 Linux 当前的设备树。 |
| Firefly 板级 DTS/DTSI | 来自原厂 `/boot/linux-headers-6.1-arm64_arm64.deb`。解包后位于 `usr/src/linux-headers-6.1-arm64/arch/arm64/boot/dts/rockchip/`，含 PCIe、SATA 两版源码及其公共片段。 |
| Rockchip 公共 DTSI | `code/kernel/arch/arm64/boot/dts/rockchip/` 中的 `rk3588s.dtsi`、`rk3588-linux.dtsi` 等，描述 SoC 控制器和这棵内核源码使用的公共节点。 |

如需重新检查原厂源码，在主仓库根目录将 `.deb` 解包到临时目录。[Firefly 获取 Linux-Headers](https://community.t-firefly.com/en/docs/software/other/Linux-Headers/linux-headers-get)、[Firefly 编译 DTS 指南](https://community.t-firefly.com/en/docs/software/other/Linux-Headers/linux-headers-dts)

```bash
# 创建临时目录，存放原始包和解包后的源码。
vendor_dir=$(mktemp -d /tmp/aibox-vendor-dts.XXXXXX)

# 从 baseline 归档提取原厂 headers 包。
tar -xOzf baseline/baseline.tar.gz boot/linux-headers-6.1-arm64_arm64.deb \
  > "$vendor_dir/linux-headers.deb"

# 展开包内文件，便于直接查看 DTS/DTSI。
dpkg-deb -x "$vendor_dir/linux-headers.deb" "$vendor_dir/pkg"

# 列出 AIBOX 板级源码和 Firefly 公共片段。
vendor_dts="$vendor_dir/pkg/usr/src/linux-headers-6.1-arm64/arch/arm64/boot/dts/rockchip"
ls "$vendor_dts"/rk3588-firefly-aibox-3588s*.dts* \
  "$vendor_dts/rk3588-firefly-common.dtsi" "$vendor_dts/rk3588-firefly-rk806-single.dtsi"
```

## 设备树方案与改动

采用 Firefly 的板级配置和目标内核 `6.1.172` 的 Rockchip 公共 DTSI。第一轮只构建 PCIe 版。板级入口中的 `M2_SATA_OR_PCIE=0` 选择 M.2 PCIe 控制器，供 NVMe SSD 使用。原厂 SATA 版将该值设为 `1`，使同一插槽走 SATA。

已将以下 Firefly 文件接入 `code/kernel/arch/arm64/boot/dts/rockchip/`：

- `rk3588-firefly-aibox-3588s.dts` 和同名 `.dtsi`，定义板型和外设配置。
- `rk3588-firefly-common.dtsi` 和 `rk3588-firefly-rk806-single.dtsi`，提供公共外设配置和 RK806 电源配置。

| 改动 | 原因 |
| --- | --- |
| 在同目录 `Makefile` 登记 `rk3588-firefly-aibox-3588s.dtb` | 让启用 `CONFIG_ARCH_ROCKCHIP` 时的 `dtbs` 构建包含该板型。 |
| 将 `hdptxphy_hdmi0` / `hdptxphy_hdmi1` 引用改为 `hdptxphy0` / `hdptxphy1` | 目标内核的 SoC 文件使用后者。板级 HDMI PHY 和显示时钟引用需要对应到目标内核的节点。 |
| 在板级 DTSI 中从 `pmic_pins` 移除 `GPIO0_PC1` | 该引脚用于 AIBOX USB 3.0 主机口的 5 V 供电使能。沿用通用 PMIC 引脚组会把同一引脚也分配给 PMIC。 |

## 编译

在主仓库根目录执行，复用内核编译时的 `output/kernel` 和交叉工具链。`make` 目标只指定 AIBOX 的 DTB。

```bash
# 使用与 Image 相同的构建目录。
out="$PWD/output/kernel"

(
  # 让 make 的失败状态穿过 tee 返回。
  set -o pipefail

  # 编译 AIBOX PCIe 版 DTB，并保存构建日志。
  make -C code/kernel O="$out" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- \
    -j4 rockchip/rk3588-firefly-aibox-3588s.dtb 2>&1 | tee "$out/build-aibox-dtb.log"
)
```

产物位于 `output/kernel/arch/arm64/boot/dts/rockchip/rk3588-firefly-aibox-3588s.dtb`。已编译成功，并用 `fdtget` 对照原厂 PCIe 版的板名、`compatible`、FIQ 串口、TF 卡供电、eMMC、RK806、网口和 M.2 控制器状态。

```bash
# 指定刚生成的 DTB，供以下命令核对。
dtb="$out/arch/arm64/boot/dts/rockchip/rk3588-firefly-aibox-3588s.dtb"

# 核对板型，预期是 Firefly AIBOX-3588S。
fdtget "$dtb" / model

# 核对 M.2 所用控制器，预期 PCIe 为 okay，SATA 为 disabled。
fdtget "$dtb" /pcie@fe190000 status
fdtget "$dtb" /sata@fe210000 status
```

使用同一份自编 `Image` 和 initramfs 分别测试原厂 DTB 和自编 DTB。两者均进入 BusyBox，自编 DTB 还能枚举 TF 卡，见[实测结果](#实测结果)。

# 准备initramfs

## 什么是initramfs

initramfs 是 Linux 启动早期使用的内存根文件系统。本次使用 gzip 压缩的 `newc` 格式 CPIO 归档。U-Boot 将归档加载到内存并把位置交给内核，内核解包后执行 `/init`，从这里进入用户空间。U-Boot 或 `extlinux.conf` 中仍会用 `initrd` 指代这个加载项。[Linux initramfs 文档](https://docs.kernel.org/filesystems/ramfs-rootfs-initramfs.html)

常规系统可以由 `/init` 挂载正式根分区，再切换过去。本次只验证内核和设备树，BusyBox 直接运行在内存根文件系统，串口出现 `AIBOX initramfs started` 和 shell 提示符，就说明内核已执行 `/init`。

`output/results/.config` 中已确认以下选项。本次 initramfs 作为独立文件随 `Image` 启动，修改归档后可以复用已编译的 `Image`。

| 内核选项 | 用途 |
| --- | --- |
| `CONFIG_BLK_DEV_INITRD=y`、`CONFIG_RD_GZIP=y` | 接收由 U-Boot 加载的 initramfs，解包 gzip 压缩内容。 |
| `CONFIG_INITRAMFS_SOURCE=""` | 构建 `Image` 时省略自定义内置归档。 |
| `CONFIG_BINFMT_SCRIPT=y`、`CONFIG_BINFMT_ELF=y` | 执行带 `#!/bin/sh` 的 `/init` 和 AArch64 ELF 格式的 BusyBox。 |
| `CONFIG_DEVTMPFS=y`、`CONFIG_PROC_FS=y`、`CONFIG_SYSFS=y` | 支持 `/init` 挂载 `/dev`、`/proc` 和 `/sys`。 |

## 准备文件

本轮使用 Debian 的 ARM64 `busybox-static` 包。从 `.deb` 解包到 `code/busybox/`，并把其中的 `usr/bin/busybox` 复制到 `code/initramfs/busybox`。用 `file` 确认该二进制是 AArch64、静态链接。[Debian ARM64 busybox-static](https://packages.debian.org/trixie/arm64/busybox-static)

从主仓库根目录执行。`deb` 填入下载的文件路径。

```bash
# 读取 Debian 包的名称、版本和架构，核对 busybox-static 和 arm64。
deb="$HOME/Downloads/busybox-static_1.37.0-6+b9_arm64.deb"
dpkg-deb -f "$deb" Package Version Architecture

# 展开包内文件，并将 BusyBox 二进制复制到归档的输入目录。
mkdir -p code/initramfs
dpkg-deb -x "$deb" code/busybox
install -m 0755 code/busybox/usr/bin/busybox code/initramfs/busybox

# 确认文件为 AArch64 ELF 且 statically linked。
file code/initramfs/busybox
```

| 文件 | 用途 |
| --- | --- |
| `code/initramfs/busybox` | 提供 shell、`mount`、`uname` 和 `cat` 等命令。 |
| `code/initramfs/init` | 内核启动的第一个用户空间进程。挂载 `/dev`、`/proc` 和 `/sys`，打印 `AIBOX initramfs started`，再把交互 shell 接到 `/dev/console`。 |
| `code/initramfs/files.txt` | `gen_init_cpio` 的打包清单，指定归档路径、文件权限、BusyBox 命令链接和 `/dev/console` 字符设备（主设备号 `5`、次设备号 `1`）。清单将归档里的 `/init` 设为 `0755`。 |

清单里的源文件路径相对于执行打包命令的目录。当前 `files.txt` 使用以下两条记录，所以从主仓库根目录打包。

```text
file /bin/busybox code/initramfs/busybox 0755 0 0
file /init code/initramfs/init 0755 0 0
```

BusyBox 的 `/bin/sh`、`/bin/mount` 等命令由归档里的符号链接提供。`/dev/console` 也随归档创建，供内核启动 `/init` 时接通控制台。

## 打包到 results

使用编译内核时生成的 `output/kernel/usr/gen_init_cpio`。它在开发主机上运行，可以根据清单直接把设备节点写入归档，无需 `sudo`。

```bash
# 创建保存启动产物的目录。
mkdir -p output/results

(
  # 打包或压缩失败时让整条管道返回非零状态。
  set -o pipefail

  # 按清单生成 cpio 归档，压缩后写入 results。
  output/kernel/usr/gen_init_cpio code/initramfs/files.txt |
    gzip -n > output/results/initramfs-aibox-lab.cpio.gz
)
```

最终启动文件为 `output/results/initramfs-aibox-lab.cpio.gz`，与同目录的 `Image` 和 AIBOX 板级 DTB 一起交给 U-Boot 加载。



# 写TF card

本轮从板载 eMMC 启动原厂 U-Boot，由它读取 TF 卡上的 `Image`、DTB 和 initramfs。实验卡采用 GPT 和单个 512 MiB 的 FAT32 分区，GPT 分区名为 `boot`，文件系统卷标为 `AIBOXBOOT`。分区从 LBA 32768（16 MiB）起，沿用[路线图](roadmap.md#最终产物在-tf-卡上的布局)中的启动文件偏移。本轮它是第 1 分区，后续加入 `uboot` 分区时再调整编号。

## 确认 TF 卡分区

在开发主机插卡前后各执行一次 `lsblk`，按新增设备、容量和挂载点确认 TF 卡。本次主机上的整盘和分区分别为 `/dev/mmcblk0` 和 `/dev/mmcblk0p1`。使用 USB 读卡器时，设备名也可能是 `/dev/sdX` 和 `/dev/sdX1`。

```bash
lsblk -o PATH,SIZE,TYPE,PTTYPE,START,LOG-SEC,FSTYPE,LABEL,MOUNTPOINTS
```

已有同样布局的 GPT 实验卡时，可直接挂载并更新文件。重做实验卡前，关闭使用该目录的文件管理器窗口，在终端退出该目录，再卸载卡上的所有分区。以下分区和格式化命令会清除目标卡上的数据。在 Debian 上，`sfdisk`、`sgdisk` 和 `mkfs.fat` 分别来自 `fdisk`、`gdisk` 和 `dosfstools` 包。[Debian sfdisk 手册](https://manpages.debian.org/trixie/fdisk/sfdisk.8.en.html)

```bash
# 根据 lsblk 的结果替换整盘设备名和分区设备名。
disk=/dev/REPLACE_WITH_TF_DISK
part=/dev/REPLACE_WITH_TF_PARTITION

# 按 512 字节逻辑扇区创建 GPT 和一个 512 MiB 分区。
(
  set -e
  test -b "$disk"
  test "$(lsblk -dn -o TYPE "$disk")" = disk
  test "$(lsblk -dn -o LOG-SEC "$disk")" = 512
  test -z "$(lsblk -nr -o MOUNTPOINTS "$disk")"
  sudo sfdisk --lock=yes --wipe=always --wipe-partitions=always "$disk" <<'EOF'
label: gpt
first-lba: 34
start=32768, size=1048576, type=EBD0A0A2-B9E5-4433-87C0-68B6B72699C7, name="boot"
EOF
  sudo udevadm settle
)
```

写完分区表后读取整盘，检查主、备用 GPT 各自的表头与分区项。卡尾此前出现过写入后读不到备用 GPT 的现象，原因待查。若输出只有备用 GPT 异常，且主表头和主分区项 CRC 都有效、分区位置正确，可以用卡头主表继续本轮启动实验，并把备用表异常记入日志。主表也报错时先停下。检查完整输出，`sgdisk` 在读入时可能提示用主表重建备用表，之后仍打印 `No problems found`。[Debian sgdisk 手册](https://manpages.debian.org/trixie/gdisk/sgdisk.8.en.html)

```bash
sudo sgdisk --verify "$disk"
sudo sgdisk --info=1 "$disk"
lsblk -o PATH,PTTYPE,START,SIZE,PARTLABEL,FSTYPE,FSVER,LABEL,MOUNTPOINTS "$disk"
```

确认第 1 分区名为 `boot`，起始扇区为 `32768`，末扇区为 `1081343`。确认分区未挂载后，再格式化。

```bash
(
  set -e
  test "$(lsblk -dn -o PKNAME "$part")" = "${disk##*/}"
  test "$(lsblk -dn -o START "$part")" = 32768
  test "$(lsblk -dn -o PARTLABEL "$part")" = boot
  test -z "$(findmnt -rn -S "$part")"
  sudo mkfs.fat -F 32 -n AIBOXBOOT "$part"
)
```

## 写入启动文件和 extlinux 配置

以可写方式挂载 TF 卡分区。桌面环境未自动挂载时，可执行 `udisksctl mount -b "$part"`，其中 `part` 为实际分区设备。从主仓库根目录执行下面的命令，将 `part` 和 `mnt` 改成 `lsblk` 显示的实际设备和挂载点。

两个启动项共享同一个 `Image` 和 initramfs，只切换 DTB。默认先用原厂 PCIe 版 DTB 建立对照，再从菜单选择自编 DTB。串口参数沿用原厂启动日志里的 `earlycon` 和 `console`，由 initramfs 的 `/init` 启动 BusyBox。[U-Boot extlinux 配置说明](https://docs.u-boot.org/en/v2026.10/usage/pxe.html)

```bash
part=/dev/REPLACE_WITH_TF_PARTITION
mnt=/media/kailong/AIBOXBOOT
results="$PWD/output/results"
dtb=rk3588-firefly-aibox-3588s.dtb
vendor_dtb="$PWD/baseline/boot/$dtb"
vendor_name=rk3588-firefly-aibox-3588s-vendor.dtb
initramfs=initramfs-aibox-lab.cpio.gz

(
  set -e
  # 确认目标挂载点对应 TF 卡分区，且 FAT 文件系统可写。
  findmnt -rn -M "$mnt" -S "$part" -t vfat -O rw
  for src in "$results/Image" "$results/$dtb" "$results/$initramfs" "$vendor_dtb"; do
    test -s "$src"
  done

  cp "$results/Image" "$results/$dtb" "$results/$initramfs" "$mnt/"
  cp "$vendor_dtb" "$mnt/$vendor_name"
  mkdir -p "$mnt/extlinux"
  cat > "$mnt/extlinux/extlinux.conf" <<'EOF'
default vendor-dtb
timeout 50
menu title AIBOX-3588S kernel test

label vendor-dtb
  menu label AIBOX - vendor DTB
  kernel /Image
  fdt /rk3588-firefly-aibox-3588s-vendor.dtb
  initrd /initramfs-aibox-lab.cpio.gz
  append earlycon=uart8250,mmio32,0xfeb50000 console=ttyFIQ0 irqchip.gicv3_pseudo_nmi=0 rdinit=/init

label built-dtb
  menu label AIBOX - rebuilt DTB
  kernel /Image
  fdt /rk3588-firefly-aibox-3588s.dtb
  initrd /initramfs-aibox-lab.cpio.gz
  append earlycon=uart8250,mmio32,0xfeb50000 console=ttyFIQ0 irqchip.gicv3_pseudo_nmi=0 rdinit=/init
EOF

  sync
  # 逐个比对卡上文件，确认内容与源文件一致。
  for name in Image "$dtb" "$initramfs"; do
    cmp "$results/$name" "$mnt/$name"
  done
  cmp "$vendor_dtb" "$mnt/$vendor_name"
  cat "$mnt/extlinux/extlinux.conf"
  sudo umount "$mnt"
)
```

重新插卡后可再次核对主、备用 GPT 和启动文件。若卡在正常读写挂载后变为只读，或重新插卡后文件内容不一致，先检查主机日志中的 FAT 和 I/O 错误，再排查卡和读卡器。

## 本次写卡结果

在开发主机通过 UDisks 将 `/dev/mmcblk0` 从 MBR 改为 GPT，创建 `/dev/mmcblk0p1`。卡报告 61,440,000 个 512 字节扇区，`boot` 分区实测为 LBA 32768–1081343，格式为 FAT32，卷标为 `AIBOXBOOT`。

分区后绕过块设备页缓存，直接读回卡头和卡尾，再用 `sgdisk` 校验。主 GPT 表头和主分区项均通过校验，备用表头和备用分区项均报错。卡尾最后一个扇区（LBA 61439999）读回的数据没有 GPT 表头签名 `EFI PART`。原因仍未查明。

```text
Main header: OK
Backup header: ERROR
Main partition table: OK
Backup partition table: ERROR
```

本轮使用卡头主 GPT 继续。已写入 `Image`、原厂和自编 DTB、initramfs 及 `extlinux/extlinux.conf`。卸载后以只读方式重新挂载，逐个比对这五个文件，均与源文件一致。校验后已卸载 TF 卡。

## 上板验收

盒子断电后插入 TF 卡，按[原厂基线记录](baseline.md#1-抓取上电串口日志开发主机)连接 Console，再上电记录串口日志。原厂 U-Boot 中 TF 卡是 `mmc 1`，本卡的 FAT 分区是第 1 分区。自动启动时查看是否扫描 `mmc 1:1`、读到 `/extlinux/extlinux.conf`，再加载 `Image`、所选 DTB 和 initramfs。

上电时按 `Ctrl+C` 中断自动启动。在 U-Boot 的 `=>` 提示符下确认能读到启动文件，再显式启动 TF 卡。若分区编号与本记录不同，按 `mmc part` 的输出调整 `1:1`。[Rockchip U-Boot 的 extlinux 启动命令](https://github.com/rockchip-linux/u-boot/blob/next-dev/include/config_distro_bootcmd.h#L309-L311)

```text
mmc list
mmc dev 1
mmc part
fatls mmc 1:1 /
fatls mmc 1:1 /extlinux
sysboot mmc 1:1 fat ${scriptaddr} /extlinux/extlinux.conf
```

先用默认的 `vendor-dtb` 启动，再重启并在菜单倒计时内选择 `built-dtb`。每轮记录 U-Boot 实际读取的 DTB 文件名，确认串口显示自编内核版本 `6.1.172` 和 `AIBOX initramfs started`。进入 BusyBox 后执行以下命令，核对运行中的内核、启动参数、板名和 SD 卡枚举。用串口中的 `new ... SD...` 及随后出现的 `mmcblk` 设备行，将 TF 卡对应到 `/proc/partitions` 中的设备。

```sh
uname -r
cat /proc/cmdline
cat /proc/device-tree/model
echo
cat /proc/partitions
```

### 实测结果

- 自动启动选中 `vendor-dtb` 后，原厂 U-Boot 从 TF 卡的 `mmc 1:1` 读取启动文件。自编内核 `6.1.172` 已运行，但外部 initramfs 解包时报告 `invalid magic at start of compressed archive`。内核随后按 `root=PARTLABEL=rootfs` 挂载板载 eMMC 的 `mmcblk0p6`，执行 `/sbin/init` 并进入原厂 Debian 12。
- [手动启动复测](../log/mannually-boot-vendorDTBfailing.log#L242)使用原厂 DTB，将外部 initramfs 加载到 `0x0c000000`。执行 `booti` 前确认 gzip 签名为 `1f 8b 08`、长度为 `0xf8810`、CRC32 为 `37c031e1`。用 `booti` 的 `地址:长度` 参数启动后，内核仍报 `invalid magic` 并回退到 eMMC 上的 Debian。
- [第二次手动启动](../log/mannually-boot-vendorDTB2.log#L253)沿用同一内核、原厂 DTB、initramfs 地址和 CRC32。把 `initrdmem=0x0c000000,0xf8810` 加入内核命令行，并执行 `booti ${kernel_addr_r} - ${fdt_addr_r}`。内核执行了 `/init`，串口出现 `AIBOX initramfs started`，在 BusyBox 中运行 `uname -a` 得到 `6.1.172`。原厂 U-Boot 传递外部 initramfs 的具体故障原因待查。
- 原厂 DTB 启动时，Linux 的 TF 卡控制器 `fe2c0000.mmc` 为 `deferred probe pending`。[自编 DTB 对照测试](../log/manually-boot-rebuilt-dtb.log#L207)沿用相同的内核、initramfs 和手动启动方式，成功进入 BusyBox。Linux 枚举出 29.3 GiB 的 SDHC 卡 `mmcblk1` 和 512 MiB 的分区 `mmcblk1p1`，板载 eMMC 为 `mmcblk0`。[TF 卡枚举日志](../log/manually-boot-rebuilt-dtb.log#L1083)

### BusyBox 关机

本实验的 `/init` 用 `exec /bin/sh -i` 启动交互 shell，因此 PID 1 是 shell。BusyBox 的普通 `poweroff` 会向 PID 1 发送关机请求，而这个 shell 没有处理该请求的逻辑。加 `-f` 后，BusyBox 直接调用内核关机接口。本轮串口在运行下列命令后输出 `reboot: Power down`。[BusyBox 源码](https://sources.debian.org/src/busybox/1:1.37.0-6/init/halt.c) · [关机日志](../log/manually-boot-rebuilt-dtb.log#L1117)

```sh
/bin/busybox poweroff -f
```
