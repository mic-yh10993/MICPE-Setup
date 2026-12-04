# MICPE-Setup 装机工具（M6）

`src/installer/MICPE-Setup.wcs` 是 MICPE 的一键装机工具：PECMD WCS 向导，
单窗口 760×520，Win11 观感（design §5.4）。启动后自动发现装机源、新手
一键装系统；以后也可以把 PE 附带到自封装系统里作 `boot.wim`。

## 技术栈：PECMD WCS

设计已定（design §5.4），本轮确认不重选：本体 <1 MB、零运行时依赖
（WPF 要 .NET FX 4.8，350–500 MB，放不进体积预算）；PECMD 支持自绘窗口、
自定义配色/字体、圆角按钮。WCS 语法是初稿，以 L3 QEMU 运行
（probe.txt + 截图）为准，和 PECMD.INI、Pin-Shortcuts.wcs 同一个口径。

## 用法

```
MICPE-Setup.wcs                       交互式；先发现装机源再显示界面
MICPE-Setup.wcs -auto "<image>"       跳过选择，直接进确认页
MICPE-Setup.wcs -cli -discoveronly    只扫描并把结果写进 probe 文件
MICPE-Setup.wcs -cli -deploy <源> <目标盘>
                                      无界面部署（CI 冒烟路径）
```

开机自弹：`PECMD.INI` 在启动后扫描各卷，找到 `install.mic` 或
`sources\install.wim` 就 `EXEC MICPE-Setup.wcs -auto "<路径>"`，并设标记
只弹一次；没找到就只起桌面。

## install.mic 协议（design §5.4.1）

探盘只认标记文件，不猜：

1. 枚举所有卷（含离线卷，先 `mountvol` 分配盘符）。
2. 卷根存在 `install.mic` → 该卷**就是**装机源卷。`install.mic` 是纯文本
   （UTF-8 或 ANSI 均可，去 BOM 后读第一行）＝ 显示用的系统名，例如
   `MICPE 定制系统 v1`；映像固定位于 `<该卷>\sources\install.wim`。
3. 没有 `install.mic` 的卷，降级匹配：`<卷>\sources\install.wim` →
   `<卷>\install.wim` → `<卷>\sources\install.esd` → `<卷>\*.esd`。
   卷根同时存在 `bootmgr`/`efi` 等 ISO 特征时，判定为挂载的安装介质。
4. 多个命中时全部列进“更换镜像”下拉，按“有 `install.mic`”优先排序。
5. 命中唯一时自动选中并把该卷 + 首行名字填进界面，同时弹出装机工具。

`install.mic` 协议也要写进 README，让第三方封装也能用。

## 执行步骤（向导内自动串行）

1. 二次确认（显示磁盘号、分区号、将清空的分区、镜像路径）。
2. 卸载目标卷 → 格式化 NTFS（卷标与用户选的一致；仅在勾选“格式化系统分区”时执行）。
3. `dism.exe /English /Apply-Image /ImageFile:<wim> /Index:<index> /ApplyDir:<target>`（esd 也走 DISM；gho 不做）。
4. 无人值守（可选，默认不写）：未勾选则目标系统正常进 OOBE；勾选则把
   选定的 `autounattend.xml` 写到目标分区根目录。
5. `bcdboot <target>\Windows /s <boot> /f ALL`（UEFI+BIOS 双写；仅在勾选
   “自动修复引导”时执行）。
6. 完成页：重启 / 关机 / 查看日志。

“写入 OEM 信息”复选框已于 2026-12-04 从向导删掉：往目标系统写 OEM
注册表值必须在 PE 里操作注册表，违反用户 2026-11-17 23:43 的决定
（“一切注册表导入必须在 Action CI 挂载导入，禁止进 PE 后再导入”，
由 `tests/NoRegistryWrites.Tests.ps1` 强制执行）。一个没有实现的可见
复选框会误导用户，所以删掉而不是留着当空操作。

## 校验规则（Review Focus）

| # | 规则 | 落点 |
|---|---|---|
| 1 | 卷根有 `install.mic` 但映像缺失 → 明确报“标记存在但映像缺失”，绝不静默跳到下一个卷或开始安装 | `Find-InstallSource` 返回 `Broken=$true` 的条目；`.wcs` 的 `AddSource` 同样处理 |
| 2 | 空间不足 → apply 前拒绝 | `Test-TargetSpace`（索引未压缩大小 ×1.15）；`.wcs` 应用前调它 |
| 3 | 多索引 → 列出版本让用户选，默认选中与 `install.mic` 首行匹配的那个，匹配不到默认第一个 | `Select-DefaultIndex`（全等优先 → 包含 → 第一个） |
| 4 | 目标卷不得是 PE 所在卷或镜像所在卷 | `Test-TargetSafety`；`.wcs` 的 `CheckTarget` 同样处理 |
| 5 | 坏卷跳过，不整体失败 | `Find-InstallSource` 每个根独立 try/catch，只写警告 |

## 配置（MICPE-Setup.ini）

| 键 | 值 |
|---|---|
| `LogDir` | `X:\Program Files\MICPE\logs` |
| `MinImageBytes` | `536870912`（512 MB；小于此的映像不认） |
| `DiskGenius` | `X:\Program Files\DiskGenius.exe` |
| `UnattendDir` | `X:\Program Files\WinNTSetup\unattend` |

## 无人值守模板

直接复用预装包里现成的模板，不自己发明格式：

| 文件 | 用途 |
|---|---|
| `Program Files\WinNTSetup\unattend\Win10_x64.xml` | 全自动：zh-CN、Administrator 空密码自动登录、跳 EULA/OOBE/联网账户/无线设置 |
| `Program Files\WinNTSetup\unattend\Win7-11-Select.xml` | 通用选择式：启动时弹出填写用户名/计算机名/工作组 |

界面上也可浏览任意 `*.xml`；工具只做 `%变量%` 替换与写入，不解析语义。
默认不勾选“使用无人值守”。

## 新手保障

- 默认值就是“最可能正确”的那个：自动挑最大的 NTFS 数据分区当系统盘、
  自动挑 EFI 分区当引导。
- 空盘不报死错，而是给明确的下一步按钮（打开 DiskGenius）；分好区后点
  “重新扫描”即可，无需重启或重开工具。
- 危险操作二次确认，确认框里用**具体数字**而不是术语。
- 失败时把 dism/bcdboot 的输出落到 `X:\MICPE\logs\setup-<时间>.log`，
  界面上给“复制日志路径”按钮。
- 不提供“删除所有分区/清空磁盘”这类一键毁灭按钮（分区交给 DiskGenius，
  它是用户主动发起、可见的独立操作）。

## probe 键（design §6）

`.wcs` 的 `-cli` 模式把结果写进 `%MICPE_PROBE_FILE%`（默认
`X:\micpe-probe.txt`），供 CI 读取：

| 键 | 含义 |
|---|---|
| `installer_scan=1` | `-cli -discoveronly` 找到至少一个装机源 |
| `installer_source=marker` / `fallback` | 命中的来源类型 |
| `installer_name=<名>` | `install.mic` 首行显示名 |
| `installer_path=<路径>` | 命中的映像全路径（供 probe.cmd 的部署步使用） |
| `installer_deploy=1` | `-cli -deploy` 应用 + 引导修复成功（CLI 模式默认用第一个索引） |
| `installer_boot=1` | 目标盘上存在 `EFI\Microsoft\Boot\BCD`（probe.cmd 在部署后检查） |

## 已知缺口（M7 前必须处理）

- **PE 里没有 PowerShell（2026-12-04，已修成本仓库的无 PowerShell 预检）**：
  向导的预检（`CheckTarget` 调 `Test-DeployPrecheck`）、`-cli -deploy` 的
  索引解析，以及 `probe.cmd` 挑部署目标盘的 `Get-PSDrive`，三处原来都调
  `powershell.exe`。但出货的 boot.wim 里根本没有它：r91 与 r112 两份
  成品文件清单里 `powershell.exe` 都是 0 命中，`src/filelists/` 与
  `src/registry/` 里也没有任何 `WindowsPowerShell` 条目，构建的任何一步
  都不往 PE 里加 PowerShell（`dism.exe`、`cmd.exe`、`format.com`、
  `mountvol.exe`、`bcdboot.exe`、`reg.exe` 都在，只有它不在）。
  本仓库的修法是不依赖 PowerShell，而不是把 PowerShell 塞进 PE：
  `src/installer/CheckTarget.cmd`（纯批处理）用 `dism.exe /Get-WimInfo`
  解析索引、用 `fsutil.exe` 读目标卷可用空间，写出与 `Test-DeployPrecheck`
  同格式的四行裁决文件（索引、1/0、代码、原因）；`.wcs` 的 `CheckTarget`
  先试 PowerShell（有就用它），没跑起来就调 `CheckTarget.cmd`，两者
  任一写出裁决文件才放行，写不出就 fail-closed。`Pick-TargetDisk.cmd`
  用 `fsutil.exe` 挑剩余空间最大的卷，替代 `probe.cmd` 里无守卫的
  `Get-PSDrive`（`probe.cmd` 本身是 MIC-PE 的 QEMU 探针，留在原仓库，
  未搬进本仓库；挑盘 helper 在这里，需要时探针可直接调用它）。
  两个 helper 都是纯 ASCII + CRLF。未验证：两个 `.cmd` 没在 Windows 上
  真跑过（本机无 Windows 主机，`cmd.exe` 的解析细节只靠逐行审读），L3
  QEMU 也还没在本仓库接线；`fsutil.exe` 须在 PE 里存在（标准 System32
  工具，不存在时预检 fail-closed）。空间按整 MB 比较（1.15 规则 + 100 MB
  余量），与 `Test-TargetSpace` 的字节级比较差 1 MB 以内的舍入。
- **预检现已强制执行（有 PowerShell 时，2026-12-03）**：`CheckTarget`
  不再丢弃 `Test-TargetSpace` 的返回值，改为调 `Deploy.ps1` 新增的
  `Test-DeployPrecheck`（索引解析 + 目标安全 + 1.15 空间规则），经
  `X:\checktarget.txt` 四行裁决文件回读；`CliDeploy` 不再另写一套
  `verindex.txt` 解析，共用同一条预检。`Common.ps1` 现随安装程序
  一起进 PE（以前 `Deploy.ps1` 调 `Assert-PathExists`、
  `Discover.ps1` 调 `Write-Warn`，但 PE 里谁也没加载过 `Common.ps1`，
  裸点源直接报 `CommandNotFound`，本地已复现）。复选框也已生效：
  取消“格式化系统分区”就跳过 `mountvol` + `format`，取消“自动修复
  引导”就跳过 `bcdboot`。`bcdboot /s` 现传带冒号的盘符（以前传裸字
  母）。`-auto` 传入的镜像路径现真正生效（以前 `AutoImage` 只设不
  用）。`SUB CliMode` 缺的 `END` 已补（16 个 SUB 曾只有 15 个 END）。
- **“写入 OEM 信息”复选框已删除（2026-12-04，新仓库）**：往目标系统
  写 OEM 值必须在 PE 里操作注册表（`reg load/add` 目标离线蜂巢），但
  用户 2026-11-17 23:43 的决定是“一切注册表导入必须在 Action CI 挂载
  导入，禁止进 PE 后再导入”。本轮没有给目标离线蜂巢开例外，而是直接
  删掉了复选框（`.wcs` 的 `ENVI … .Check` 与 `CHEK …` 两行、`lang/zh-CN.txt`
  的 `CheckOem` 行），理由：一个没有实现的可见复选框会误导用户；`DoDeploy`
  注释里已写明删除原因。`tests/NoRegistryWrites.Tests.ps1` 对全部 PE
  运行时文件做 `reg add` / `reg import` / `regedit` 的 blanket 扫描，
  任何人再把 OEM 写操作加回来都会被这条测试拦下。
- **一个刚修掉的旧 bug（2026-12-03，预检测试首次跑通成功路径才发现）**：
  `Get-WimIndexes` 把 DISM 输出经 `Out-String` 后 `-split`，末尾换行
  会多出一个空串元素，而 `ConvertFrom-WimInfoOutput -Lines` 是
  `[string[]]` 且没加 `[AllowEmptyString]`，于是**每一次成功的 DISM
  查询都在参数绑定处抛错**，一个索引都解析不出来——以前没有任何测试
  跑过这条成功路径（只测过缺文件与 dism 退出非 0）。已加
  `[AllowEmptyString]` 并补了成功路径回归测试。
- **应用工具已定为 DISM（M7 决定，缺口关闭）**：`Invoke-Deploy` 与 `.wcs`
  的 `apply` 步骤原先调 `wimlib-imagex`，但它只是构建主机上的工具，从不
  进 PE。M7 改走 WinPE 自带的 `dism.exe /Apply-Image`（已在出货 boot.wim
  里两个索引都核实存在；`/Get-WimInfo` 负责版本查询，`/English` 钉死
  英文输出以便解析）。不走“把 wimlib 放进 payload”的路线：那要多带
  `wimlib-imagex.exe` + `libwim-15.dll`，还会让已备好的
  `micpe-payload.7z` 归档哈希 pin 作废。未验证：`.esd` 的 apply 是同一条 DISM 命令，Win10+
  实践中可用，但本次 L3 未覆盖；分卷 `.swm` 源发现器不返回、向导也不
  接受，故无 `/SWMFile` 分支；`/ScratchDir` 未加，若 L3 报 scratch 空间
  错误再指到目标盘。
- **QEMU 验收 harness 在 MIC-PE，不在本仓库**：MIC-PE 的 build.yml
  `Prepare data disks` 步骤（仅 `verify=full` 且 stage ∈ {m6, m7, all}）
  用 diskpart 建 VHDX 再 `qemu-img convert` 成 qcow2；`probe.cmd` 在找到
  源时调 `-cli -deploy` 装到空闲最大的卷，写 `installer_deploy=1` 并检查
  BCD 写 `installer_boot=1`。本仓库只有安装程序本身，没有接线 L3：
  `installer_deploy=1` 在本仓库的等价层验证是 headless 冒烟（见下），
  真跑一次 QEMU 须等 harness 搬过来或在 MIC-PE 侧跑。`probe.cmd` 里
  `Get-PSDrive` 挑盘那一行（:859）对应的无 PowerShell 做法是本仓库的
  `Pick-TargetDisk.cmd`，探针搬过来时直接调它。
- **m6/m7 完整构建的 payload 阻塞已解除（打包轮）**：原来
  `Invoke-PayloadStep` 用 `gh release download` 从 `payload-v1` /
  `chrome-v1` / `office-v1` 拉资产，三个 tag 在 GitHub 上都不存在
  （2026-11-17 API 实测 404），stage m5/m6/m7 的 Build 会在 payload
  步骤失败。打包轮改走仓库 `app/` 分卷（拼回、验哈希），不再下载；
  三个旧 Release 已于分卷版验证通过后删除。
- **交互界面仍有三处没接线（2026-12-03，文件内核实）**：① 版本下拉
  `VerList` 与磁盘表 `DiskTable` 从未被填过——`RefreshVersions` 只跑
  `dism /Get-WimInfo` 不解析输出，`RefreshDisks` 只跑 `PART list disk`
  不填表；没有已核实的 PECMD 写法能把命令输出填进 LIST，只能等 L3
  再定。② 交互模式下没有任何代码把用户在 `DiskTable` 里的选择写进
  `TargetDrive`（全文件只有 `CliDeploy` 给它赋值），所以交互式“开始
  安装”目前拿不到目标盘。③ `.wcs` 的发现分支比 `Discover.ps1` 少两
  样：卷根 `*.esd` 兜底与 512 MB 映像大小门槛（`.wcs` 只判文件存在），
  同样是没有已核实的 PECMD 写法才没补。
- `.wcs` 的 PECMD 语法是初稿，未经 PECMD 实际解析；L3 QEMU 运行时以
  probe.txt + 截图为准。
