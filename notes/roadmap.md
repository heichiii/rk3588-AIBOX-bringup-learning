# 资源

## 硬件

### Firefly AIBOX-3588S

- **SoC**　Rockchip RK3588S，ARM64（4 × Cortex-A76 + 4 × Cortex-A55），Mali-G610 MP4 GPU，6 TOPS NPU。[Firefly 规格书（第 4 页）](https://download.t-firefly.com/Spec/Computers/AIBOX-3576_AIBOX-3588_AIBOX-3588S_Specification_EN.pdf#page=4)
- **本机配置**　16 GiB LPDDR5，板载 eMMC 在 Linux 中识别为 `mmcblk0`（29.1 GiB），原厂固件从 eMMC 启动。来源为仓库历史提交 `7c71d85` 中的 `log/picocom-boot-115200.log`。
- **供电与接口**　DC 12 V、1 个千兆网口、2 个 USB 3.0、HDMI、TF（microSD）卡槽。底部 M.2 插槽支持 PCIe NVMe 或 SATA SSD。[Firefly 接口图](https://community.t-firefly.com/docs/products/computers/AIBOX-3588S/started)、[Firefly 规格书（第 4 页）](https://download.t-firefly.com/Spec/Computers/AIBOX-3576_AIBOX-3588_AIBOX-3588S_Specification_EN.pdf#page=4)
- **调试串口**　使用标有 `Console` 的 USB-C 口。原厂串口设置为 `115200 8N1`，关闭软硬件流控。[Firefly 硬件功能使用](https://community.t-firefly.com/docs/products/computers/AIBOX-3588S/software-development/board-usage)
- **烧录与恢复**　固件烧录使用另一个 USB-C 口。按住 `MaskRom` 键再上电可进入 MaskRom 模式。[Firefly USB 升级固件](https://community.t-firefly.com/docs/products/computers/AIBOX-3588S/getting-started/firmware-upgrade/upgrade-firmware)

### TF card 32GB

也许虚标，待验证。现象是在末尾写备份GPT的时候看似写入但实际读不到。

## 软件

- **Linux kernel（`develop-6.1`）**　Rockchip 基于 Linux 6.1 维护的板级支持包（BSP）内核，用于编译 `Image` 和板级 DTB。厂商分支包含面向 Rockchip SDK 的驱动、设备树和配置。上游 Linux 按社区流程合入各平台的支持，移植时需按目标版本核对驱动和板级设备树。[Rockchip 内核](https://github.com/rockchip-linux/kernel/tree/develop-6.1)、[上游 Linux](https://github.com/torvalds/linux)
- **U-Boot（`next-dev`）**　Rockchip 的引导程序源码，用于编译 SPL 和 U-Boot 主体，由 U-Boot 加载并启动 Linux。厂商分支使用 `make.sh` 调用 `rkbin` 的工具打包。上游 U-Boot 也支持多款 RK3588 系列板卡，按各板的 `defconfig` 构建，并用 Binman 组装启动镜像。[Rockchip U-Boot](https://github.com/rockchip-linux/u-boot/tree/next-dev)、[上游 U-Boot](https://github.com/u-boot/u-boot)、[上游 Rockchip 构建文档](https://docs.u-boot.org/en/latest/board/rockchip/rockchip.html)
- **`rkbin`**　Rockchip 单独发布的预编译固件和工具仓库，提供 DDR 初始化固件、BL31、USB Loader 所需组件及打包工具。厂商 U-Boot 打包时会用到这些文件。上游 U-Boot 的 RK3588 构建也可从这里获取 DDR 固件和 BL31。[Rockchip rkbin](https://github.com/rockchip-linux/rkbin)、[RK3588 Loader 打包配置](https://github.com/rockchip-linux/rkbin/blob/master/RKBOOT/RK3588MINIALL.ini)、[上游 RK3588 构建示例](https://docs.u-boot.org/en/v2025.10/board/theobroma-systems/tiger_rk3588.html)



# BOX的启动流程

以本机原厂 eMMC 启动为例。

1. **上电与 BootROM**　RK3588S 复位后开始执行片内 BootROM。BootROM 搜索启动介质，将早期引导程序载入片内 SRAM 并执行。[TF-A Rockchip 启动流程](https://tf-a.docs.trustedfirmware.org/en/latest/plat/rockchip.html#boot-sequence)
2. **DDR 初始化**　Rockchip DDR 固件初始化 LPDDR5，使后续阶段可以使用主内存，再进入 SPL。[U-Boot Rockchip 文档](https://docs.u-boot.org/en/latest/board/rockchip/rockchip.html)
3. **U-Boot SPL**　SPL 初始化所需的存储控制器，从启动介质将 BL31、OP-TEE（如镜像包含）和 U-Boot 主体载入内存，然后跳转到 BL31。
4. **BL31 与 OP-TEE**　BL31 在 EL3 初始化安全监控和电源管理等运行时服务。原厂镜像还会初始化 OP-TEE（BL32），之后由 BL31 交给普通世界的 U-Boot 主体（BL33）。[TF-A Rockchip 启动流程](https://tf-a.docs.trustedfirmware.org/en/latest/plat/rockchip.html#boot-sequence)
5. **U-Boot 主体**　原厂 U-Boot 读取 `extlinux.conf`，加载 Linux `Image`、板级 DTB 和配置指定的 initramfs（如有），传入内核启动参数并跳转到内核。[U-Boot Extlinux 文档](https://docs.u-boot.org/en/latest/develop/bootstd/extlinux.html)
6. **Linux 内核**　内核解析设备树和启动参数，初始化内存管理、中断和必要驱动，为执行第一个用户空间进程准备根文件系统。[Linux initramfs 文档](https://docs.kernel.org/filesystems/ramfs-rootfs-initramfs.html#what-is-initramfs)
7. **用户空间**　内核执行 PID 1。有 initramfs `/init` 时先进入早期用户空间，可由它挂载并切换到实际根文件系统。否则，内核挂载 `root=` 指定的根文件系统后启动 `/sbin/init` 等程序。原厂系统的 PID 1 是 `systemd`。[Linux initramfs 文档](https://docs.kernel.org/filesystems/ramfs-rootfs-initramfs.html#what-is-initramfs)

## 启动介质选择

| 阶段 | 谁决定、怎么改 | 本机顺序 |
| --- | --- | --- |
| **BootROM 加载 DDR 固件和 SPL** | Rockchip 将可选的探测顺序固化在片内 ROM 中。板级电路在复位时通过 `SARADC_IN0_BOOT` 电平选择预设模式。更换板级引脚配置可切换模式。移除介质或其中的有效引导镜像可使 ROM 按当前顺序继续探测。 | 根据核心板的上拉设计推断，常规模式下是 **SPI Flash → eMMC → TF 卡 → USB MaskRom**。本机底板的引脚电平和 SPI Flash 装配情况尚未核实。[Firefly 核心板规格书](https://download.t-firefly.com/Spec/CoreBorads/Core-3588SJD4%20AI_Specification_CN.pdf?v=1758256644)、[RK3588S 硬件设计指南 §2.1.4](https://dl.xkwy2018.com/downloads/RK3588S/01_Common%20Document/RK3588S%C2%A0Hardware%C2%A0Design%C2%A0Guide-V1.1-20221103.pdf#page=9) |
| **SPL 加载 BL31 和 U-Boot 主体** | Rockchip `next-dev` 的常规实现读取 SPL 设备树的 `/chosen/u-boot,spl-boot-order`。修改板级 U-Boot 设备树后，重新编译、打包并替换 BootROM 实际加载的那份 SPL。[Rockchip SPL 源码](https://github.com/rockchip-linux/u-boot/blob/next-dev/arch/arm/mach-rockchip/spl-boot-order.c#L151) | 原厂串口实测 **TF 卡（`MMC2`）→ eMMC（`MMC1`）**。下载的原厂固件设备树配置为 **TF 卡 → eMMC → `SPI flash@0` → `SPI flash@1`**，实机日志只观察到前两项。 |
| **U-Boot 主体查找 Linux 启动配置** | 原厂自动启动流程按环境变量 `boot_targets` 搜索。修改该变量可调整搜索顺序。[U-Boot 启动目标文档](https://docs.u-boot.org/en/latest/develop/bootstd/overview.html) | 原厂环境中 **TF 卡（`mmc1`）排在 eMMC（`mmc0`）前**。无卡时，原厂日志在 eMMC 的 `mmc 0:3` 找到 `extlinux.conf`。 |

# 移植步骤

先用原厂 U-Boot 验证自编 Linux，再换成自编 SPL 和 U-Boot，最后验证整条启动链。实验镜像写到 TF 卡，板载 eMMC 保留原厂系统。

| 步骤 | 要做的事 | 验收点 |
| --- | --- | --- |
| 1. 采集原厂基线 | 保存完整上电串口日志、板级 DTB、内核配置、分区表和 U-Boot 环境。 | 确认本机板型、TF 卡与 eMMC 的编号，以及原厂启动到用户空间的路径。 |
| 2. 编通厂商基线 | 固定 Linux、U-Boot、`rkbin` 的提交和交叉工具链。先用现有 RK3588 配置完成编译。 | 得到 Linux `Image`、DTB、SPL、U-Boot 主体及打包产物。 |
| 3. 单独验证 Linux | 适配 AIBOX-3588S 的 Linux 设备树和内核配置。用原厂 U-Boot 从 TF 卡加载自编 `Image`、板级 DTB 和最小 BusyBox initramfs。 | 串口显示自编内核版本，进入 BusyBox shell。 |
| 4. 移植 SPL 和 U-Boot | 派生 AIBOX 板级 `defconfig` 和 U-Boot 设备树，先打通串口、TF 卡供电和 SDMMC。用 `rkbin` 将自编 SPL、U-Boot 主体和所需固件打包到 TF 卡。 | 冷启动日志看到自编 SPL 和 U-Boot 的版本，能进 `=>` 并读取 TF 卡文件。 |
| 5. 验证整条启动链 | 先在自编 U-Boot 中手动启动已验证的 Linux，再配置 `extlinux.conf` 实现自动启动。 | 多次断电重启都能从实验卡进入用户空间，拔卡后能启动原厂系统。 |
| 6. 验证外设和正式根文件系统 | 按需验证 eMMC、网口、USB 等外设，再接入目标根文件系统。 | 目标系统可登录，所需外设可用。保存镜像、配置、版本和验收日志。 |

## 最终产物在 TF 卡上的布局

沿用厂商 U-Boot 的分体镜像布局，按 512 字节逻辑扇区计算。最小验收镜像使用 BusyBox initramfs。

| 卡上位置 | 内容 | 谁读取 |
| --- | --- | --- |
| 卡头与卡尾 | 卡头存放保护 MBR 和主 GPT，卡尾保留备用 GPT。 | 分区解析工具、U-Boot 和 Linux |
| LBA 64（32 KiB），分区外裸写 | `idblock.bin`，包含 DDR 初始化固件和自编 SPL。 | 从 TF 卡加载早期引导镜像时的 BootROM |
| GPT 第 1 分区 `uboot`，LBA 16384–24575（8–12 MiB，4 MiB） | 从分区起点裸写 `uboot.img`（FIT），包含 U-Boot 主体、BL31 和本方案使用的 OP-TEE。 | SPL 按分区名查找，固定扇区回退时也从 LBA 16384 读取。 |
| GPT 第 2 分区 `boot`，LBA 32768（16 MiB）起，FAT32 | `/Image`、`/rk3588-firefly-aibox-3588s.dtb`、`/initramfs-aibox-lab.cpio.gz`。最终自动启动配置放在 `/extlinux/extlinux.conf`。 | U-Boot 主体从文件系统读取。 |

最小系统的根文件系统在 initramfs 中。接入持久根文件系统时，为 `boot` 分区设定结束位置，在其后划出 `rootfs` 分区，并在内核启动参数中指向它。

