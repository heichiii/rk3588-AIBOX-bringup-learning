# 启动流程

## 一、上电

接通电源
   ↓
板上电源电路建立各路电压
   ↓
启动所需的电源、时钟达到要求，CPU 保持复位
   ↓
复位电路按规定释放复位
   ↓
CPU 从硬件规定的复位入口取指
   ↓
执行 BootROM 第一条指令

## 二、BootROM

CPU 开始执行 BootROM
        ↓
建立最基本的运行环境
        ↓
按启动选择规则探测介质： RK3588 平台的默认介质顺序为 `SPI → eMMC → SD/TF → USB 下载`，具体受启动选择配置影响。
        ↓
找到并识别 Rockchip 格式的启动镜像
        ↓
将 DDR 初始化程序加载到片内 SRAM，执行它
        ↓
DDR 可用后，按启动协议继续装载、执行后续程序
        ↓
根据镜像中的信息，加载SPL到内存，执行SPL启动代码

## 

## 三、SPL

1. **完成自身和必要硬件的初始化。** 建立自己的运行环境，准备访问 SPI、eMMC、TF 卡等启动介质。
2. **寻找后续固件。** 按 SPL 自己的策略选择介质，这个顺序可以与 BootROM 不同。firefly原厂SPL的介质选择顺序是`TF → eMMC → SPI flash@0 → SPI flash@1`
3. **读取、校验并放置固件。** 将 U-Boot 主体、BL31、可选的 OP-TEE，以及相应设备树等放到规定的内存地址；按镜像配置完成校验、解压等操作。
4. **交给 BL31 执行。** BL31 建立安全监控运行环境，再进入 U-Boot 主体。



## 四、BL31+BL32
`Arm的特权模型`

**BL31 是运行在 ARM 最高权限级别 EL3 的固件，主要负责安全监控，以及 CPU 电源状态等底层服务。** 它通常由 TF-A（Trusted Firmware-A）提供。

它有两个阶段的职责：

- **启动时：**建立安全监控环境，准备安全世界与普通世界之间的切换，并将控制权交给后续程序。
- **系统运行时：**驻留在内存中，处理 Linux 等软件通过 `SMC` 指令发起的服务请求。例如，Linux 可以通过 PSCI 接口请求启动其他 CPU 核、关闭 CPU 核或关闭系统。

因此，**BL31 跳转到 U-Boot 后并没有退出，也不会一直占着 CPU 执行；它会在收到相应调用时重新获得控制权。**

## 五、U-Boot

**U-Boot 是一个开源的启动引导程序（Bootloader），负责把硬件和系统准备好，再把执行权交给 Linux。** 可以把它理解为：上电后的早期固件已经让 CPU、DDR 能工作，U-Boot 接着决定“启动哪个系统、从哪里读取、带什么参数启动”。

我们前面提到的 **SPL 和 U-Boot 主体，都可以来自 U-Boot 项目**。当前流程中的 BL33 指的是功能更完整的 U-Boot 主体：

```
DDR 初始化 → SPL → BL31 → 初始化 OP-TEE
                        ↓
                   U-Boot 主体
                        ↓
                      Linux
```

它的主要职责和动作是：

| 职责               | 实际动作                                                   |
| ------------------ | ---------------------------------------------------------- |
| 建立自身运行环境   | 准备栈、内存管理等；通常将自身搬到合适的 DDR 区域运行      |
| 初始化启动所需设备 | 初始化串口、eMMC、TF 卡、网络等所需设备和驱动              |
| 决定怎么启动       | 读取环境变量、启动配置，选择介质、系统或恢复模式           |
| 加载系统           | 将 Linux 内核、设备树、可选的 initramfs 读入 DDR           |
| 准备启动参数       | 设置内核命令行，更新设备树中的内存、initramfs 等信息       |
| 交给内核           | 按 ARM64 启动约定准备 CPU 状态和寄存器，然后跳转到内核入口 |

**在我们这台 AIBOX 的原厂启动中，已经观察到的动作是：**

```
进入 U-Boot 主体
    ↓
显示版本和自动启动提示
    ↓
扫描 eMMC 的 mmc 0:3
    ↓
读取 /extlinux/extlinux.conf
    ↓
根据配置加载 Image、DTB、initrd 到 DDR
    ↓
准备内核参数
    ↓
跳转到 Linux 内核
```

U-Boot 还提供交互命令行。打断自动启动后，可以查看内存、读写存储、通过网络下载内核、修改启动参数，或者手动启动系统。这也是我们移植和调试内核时会用到它的原因。

**Linux 启动后，会用自己的驱动接管硬件。** U-Boot 的主要工作到这里就结束了；它不像 BL31、OP-TEE 那样，通常还要驻留并为 Linux 提供运行时服务。

## 六、Kernel

# 移植


**一张能独立启动的 TF 卡**

以 RK3588S 的主线 U-Boot、512 字节扇区和你现在的 BusyBox initramfs 为例，整张卡可以这样布局：

TF 卡（从卡头往后看）
│
├─ LBA 0 附近                 分区表
│
├─ LBA 64（32 KiB）           idbloader.img
│                             └─ IDB 镜像头 + DDR 初始化程序 + SPL
│
├─ LBA 16384（8 MiB）         u-boot.itb
│                             └─ U-Boot 主体 + BL31 + U-Boot 自用的 DTB
│                                可按构建配置包含 OP-TEE
│
└─ 例如从 16 MiB 开始         第 1 分区（FAT32）
                              ├─ Image
                              ├─ rk3588-firefly-aibox-3588s.dtb
                              ├─ initramfs-aibox-lab.cpio.gz
                              └─ extlinux/
                                 └─ extlinux.conf（用 extlinux 自动启动时）

- 前两段由固定位置读取。 BootROM 从 LBA 64 读 idbloader.img，SPL 按典型主线配置从 LBA 16384 读 u-boot.itb。主线构建生成的 u-boot-rockchip.bin 已经把这两段按偏移排好，把这个组合镜像写到 LBA 64 即可。16 MiB 只是第一个分区的示例起点，实际要确认它在组合镜像末尾之后。 U-Boot 烧录说明 · U-Boot 打包定义 · SPL 扇区配置
- Linux 的三个文件按路径读取。 U-Boot 主体启动后，从 FAT32 分区读 /Image、Linux 用的板级 .dtb 和 initramfs，再把控制权交给内核。可以在串口手动加载，也可以用 extlinux.conf 指定文件路径和内核参数。你现在的 BusyBox 用户空间在 initramfs 里，因此只需要一个文件系统分区。如果以后改用卡上的 Debian 等持久根文件系统，可以再加一个 ext4 rootfs 分区，并在内核参数里指向它。 U-Boot Extlinux 文档 · 项目的手动启动记录

## U-boot
移植U-Boot最终的产物是TF卡中的idbloader.img（id block loader）和u-boot.itb （Image Tree Blob）.
