# MICPE-Setup — 一键装机工具

MICPE 的一键装机工具：PECMD WCS 向导（单窗口 760×520），启动后自动发现装机源、一键装系统。GPL-3.0 开源。

本仓库 2026-12-04 从 MIC-PE（mic-yh10993/MIC-PE）分出：只搬安装程序本身，不含 PE 启动链、注册表构建与 QEMU 验收 harness（那些仍在 MIC-PE）。

## 用法

```
MICPE-Setup.wcs                       交互式；先发现装机源再显示界面
MICPE-Setup.wcs -auto "<image>"       跳过选择，直接进确认页
MICPE-Setup.wcs -cli -discoveronly    只扫描并把结果写进 probe 文件
MICPE-Setup.wcs -cli -deploy <源> <目标盘>
                                      无界面部署（CI 冒烟路径）
```

装机源发现用 `install.mic` 协议：卷根有 `install.mic` 的卷就是装机源卷（第一行是显示用的系统名，映像固定在该卷 `\sources\install.wim`）；没有标记的卷降级匹配 `sources\install.wim` → `install.wim` → `sources\install.esd` → `*.esd`。详见 `docs/installer.md`。

## 仓库结构

| 路径 | 内容 |
|---|---|
| `src/installer/MICPE-Setup.wcs` | PECMD 向导本体 |
| `src/installer/MICPE-Setup.ini` | 配置（日志目录、最小映像 512 MB 等） |
| `src/installer/Deploy.ps1` | 索引解析、目标校验、DISM 应用、引导修复 |
| `src/installer/Discover.ps1` | `install.mic` 源发现（纯函数） |
| `src/installer/CheckTarget.cmd` | 无 PowerShell 预检（dism.exe + fsutil.exe，纯批处理） |
| `src/installer/Pick-TargetDisk.cmd` | 无 PowerShell 挑盘（fsutil.exe，纯批处理） |
| `src/installer/lang/zh-CN.txt` | 界面文案（与 .wcs 保持一致） |
| `src/build/lib/Common.ps1` | 共享 helper（断言、日志、字节格式化） |
| `src/build/lib/Installer.ps1` | 把安装程序拷进 boot.wim（`Program Files\MICPE\MICPE-Setup\`） |
| `src/shell/PECMD.INI` | PE 启动后找到装机源就自弹向导 |
| `tests/` | Pester 测试（Fake-Dism 模拟 dism.exe） |
| `scripts/Test-Syntax.ps1` | PowerShell 语法检查 |

## 没有 PowerShell 也能装

出货的 boot.wim 里根本没有 `powershell.exe`，所以预检与挑盘都不能依赖它：

- `CheckTarget` 先试 PowerShell（`Test-DeployPrecheck`），没跑起来就调 `CheckTarget.cmd`——用 `dism.exe /Get-WimInfo` 解析索引、用 `fsutil.exe` 读可用空间，写出同样的四行裁决文件（索引、1/0、代码、原因），写不出就挡住安装。
- 挑盘用 `Pick-TargetDisk.cmd`（`fsutil.exe`，挑剩余空间最大的卷），替代原来 `probe.cmd` 里无守卫的 `Get-PSDrive`。

两个 `.cmd` 都是纯 ASCII + CRLF；空间按整 MB 比较（1.15 规则 + 100 MB 余量）。**未验证**：两个 `.cmd` 没在 Windows 上真跑过（本机无 Windows 主机，只靠逐行审读），L3 QEMU 也还没在本仓库接线。

## 注册表铁律

用户 2026-11-17 23:43 的决定：“一切注册表导入必须在 Action CI 挂载导入，禁止进 PE 后再导入。”`tests/NoRegistryWrites.Tests.ps1` 对全部 PE 运行时文件做 `reg add` / `reg import` / `regedit` 的 blanket 扫描。“写入 OEM 信息”复选框因此已于 2026-12-04 直接删掉（而不是留着当空操作）。

## 本地验证

```powershell
# 语法检查（pwsh 7.4+）
scripts/Test-Syntax.ps1 -Path src,tests,scripts

# Pester（Pester 6.x）
Invoke-Pester -Path tests -Output Detailed
```

“编译好”的含义：PECMD `.wcs` 没有编译器，由 PECMD.exe 解释执行；本仓库的“编译好”指语法检查全过 + Pester 全过 + 集成位置正确（`Program Files\MICPE\MICPE-Setup\`）+ headless 冒烟在等价层跑通。L3 QEMU 真跑不在本仓库做。

## 许可证

GNU General Public License v3.0（见 `LICENSE`）。Copyright (C) SYSTEM-Intel-MIC。

## 原生 GUI（feature/native-gui）

`src/gui/MICPE-setup.cpp`：原生 Win32 GUI，无 PowerShell/.NET 依赖，静态运行库。
借用户提供的 GPT 草案骨架重写（后台线程+日志、护栏），补齐 install.mic
自动发现、DISM 索引列表、磁盘号/卷 GUID 身份、1.15 空间预检、日志落盘；
禁装 PE 卷、源/目标同卷拦截、确认默认否、不自动清盘/重启、无注册表写入。
CI（`.github/workflows/build.yml`，windows-latest）构建并上传 exe artifact。
PE 内真跑与 builder 白名单集成待后续验证，不声称已集成。
