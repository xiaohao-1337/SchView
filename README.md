<h1 align="center">SchView</h1>

<p align="center">
  <strong>在 Mac 上查原理图连接，按位号或丝印定位 Allegro PCB 上的器件。</strong>
</p>

<p align="center">
  OrCAD Capture (<code>.DSN</code>) · Altium Designer (<code>.PrjPcb</code> / <code>.SchDoc</code>) · Cadence Allegro (<code>.brd</code>) · 本地离线只读 · 简体中文 / English
</p>

<p align="center">
  <a href="https://github.com/xiaohao-1337/SchView/releases/latest/download/SchView-macOS-universal.zip"><strong>下载 macOS 通用版</strong></a> ·
  <a href="https://github.com/xiaohao-1337/SchView/releases">版本记录与校验值</a> ·
  macOS 13 及以上 · Apple 芯片和 Intel Mac
</p>

<p align="center">
  <a href="#平时调板写驱动怎么用">使用场景</a> ·
  <a href="#pcb-查看优势">PCB 查看优势</a> ·
  <a href="#30-秒上手跟着示例走一遍">快速上手</a> ·
  <a href="#从源码构建">源码构建</a> ·
  <a href="#支持范围与验证">支持范围</a> ·
  <a href="#合规代码来源与使用边界">合规与许可</a>
</p>

---

调新板子的时候，代码里写的是 GPIO 端口名，示波器探头却得在板子上找测试点。以前在 Mac 上干活，要么专门开虚拟机装一套庞大的 EDA，要么催硬件同事导 PDF、导网表，翻十几页图纸还容易看串行。

**SchView 就是为了省掉这步折腾。** 手里只要有任意一条线索——引脚名、网络名，或者板子上的丝印位号——直接搜出来就能定位到图纸，再顺着走线跨页摸清另一头接在哪。整个过程完全离线、只读打开，不会动到原文件，也不用装任何原厂 EDA 软件。

## 平时调板、写驱动怎么用

| 调板时常遇到的问题 | 在 SchView 里怎么查 |
| --- | --- |
| **配串口时**，哪个复用脚真正引到了排针或接插件？ | 直接搜引脚功能名（比如 `UART0_TX`），选中候选脚再点 **查找连接**。以自带的 Clay R6 示例为例，`U5.36` 复用带 `UART0_TX`，顺着网一眼就能看到它接到了 `J7.6`。 |
| **对设备树或驱动时**，外设的使能脚归哪个 GPIO 管？ | 搜外设引脚名或直接敲 `位号.脚号`，点选引出线，从同网端点一键跳到 MCU 所在页，核对端口名和物理脚号即可。 |
| **准备抓波形时**，示波器探头该往哪儿落？ | 搜网络名或从已知引脚出发高亮整条网，在端点列表里直接挑出同网的测试点（如 `TP20`），按位号去板子上找就行。 |

## 30 秒上手：跟着示例走一遍

下载 Release 附件 `SchView-macOS-universal.zip`，解压后将 `SchView.app` 拖入“应用程序”。发布包采用本地临时签名，未经 Apple 公证。可用 `shasum -a 256 SchView-macOS-universal.zip` 核对发布页上的 SHA-256。

打开 `SchView.app`，按 <kbd>⌘O</kbd> 就能载入 OrCAD 主 `.dsn` 或 Altium 工程 `.PrjPcb`；如果手头只有单张 Altium 图纸，直接打开 `.SchDoc` 也可以。多页工程记得保留子图原本的相对目录，万一碰到缺页，点 **定位子图目录** 补上即可。

想先试试手感，可以用内置的 **Clay R6** 示例找一下充电使能信号的测试点：

1. 在欢迎页点 **试用 Clay R6 示例**，按 <kbd>⌘F</kbd> 搜 `U1.5`，点结果直接落到充电芯片的 `EN_B` 引脚。
2. 点第 5 脚左侧的引出线，再点 **查找连接**。右侧会列出 `USB_SEL` 网络的 3 个端点，其中 `TP20.1` 就是板上可以下探头的测试点。
3. 点端点列表里的 `U5.84`，画布自动跳到主控页，能看到它对应 `PTC12`。这时代码里对 `PTC12`，板子上量 `TP20`，按 <kbd>⌘[</kbd> 还能一键退回刚才的充电电路。

> 橙色高亮标出当前追踪的网络；如果引脚和导线挨得太密，点选前可先预览候选再确认。

### 日常看图顺手的小细节

- **原理图与 PCB 分窗查看**：用 <kbd>⌘O</kbd> 同时选中 DSN 和 BRD，或在看图时再打开另一份文件。每个窗口保留各自的页码、缩放、搜索和选中位置。
- **按网名直查连接**：在原理图中按 <kbd>⌘F</kbd> 输入完整网名。回车精确命中唯一网络时，右栏直接列出同网引脚；点击引脚跳页，按 <kbd>⌘[</kbd> 可恢复上一次的位置和网络端点。
- **专注看图**：点 **只看图纸** 一键收起左右侧栏，按 <kbd>⌘0</kbd> 快速适配整页，点 **关闭文件** 清空当前窗口。
- **来回跳转不迷路**：用 <kbd>⌘[</kbd> 返回刚才的位置和缩放比例，跨页核对两头很省心。
- **融入 macOS**：画布跟随系统自动切换浅色 / 深色模式；界面默认随系统语言，也可以点地球图标随时切换简体中文或英文。

“关闭文件”会释放当前图纸并保留窗口。按 <kbd>⌘Q</kbd> 或关闭最后一个窗口可退出应用。SchView 在本机保留磁盘索引，用于加快下次打开文件的速度。

## PCB 查看优势

在 Mac 上按 <kbd>⌘O</kbd> 即可离线、只读打开 Cadence Allegro 原生 `.brd`。调板时，可以从驱动里的网络名、芯片的脚号或实物上的丝印开始，在板图上找到对应位置。

在密集板图上放大查看时，拖动画布可保留当前网络高亮。自 0.1.2 起，4× 至不足 8× 的整像素平移在适用时复用上一帧，只补绘新露出的区域，松手后完整重绘。大文件按批读取，以减少加载时的临时内存。

### 在 Allegro PCB 上找器件和测试点

- **按位号找器件。** 右栏的 **查找对象** 默认只勾选 **器件位号**。例如在 3588J V3 上输入 `j4`，唯一命中连接器 `J4`。点选结果或按回车，画布会将它居中并高亮。
- **直接点焊盘查信号。** 对照丝印找到器件，单击焊盘，底栏会显示位号、脚号和网名。黄框标出选中焊盘，青色标出当前可见的同网焊盘。密集或重叠位置可在底栏改选，点击空白处清除高亮。
- **按网络核对两端的焊盘。** 同一块板上，勾选 **网络** 并搜索 `UART2_TX_M0_DEBUG`，可分别定位芯片焊盘 `U2.P29` 和连接器焊盘 `J1.110`。已知脚号时可直接选 **引脚**，既支持单独脚号，也支持完整地址。用 <kbd>⌘[</kbd> 可返回刚才的位置和缩放比例。
- **按丝印、标签或封装反查位置。** 可组合勾选 **丝印** 和 **其他文字与标签**，同名文字按位置分别列出。切换类型会保留关键词。勾选 **封装符号** 则可按封装名查找板上的实例。搜索覆盖隐藏层，点选结果会显示目标所在层和对象类型。

### 多层板只看调试时关心的内容

左栏的 **图层** 按外层铜箔、丝印、板框与跨层对象、内层铜箔、装配、其他绘图层分组，可分别折叠。例如 3588J V1 有 70 个铜层及绘图层条目，左栏默认只列出其中 8 个关注层。取消勾选 **只列出关注层** 可浏览所有层，点星标自定义这块板的关注列表，下次打开同一文件会记住选择。

点 **在画布上只显示关注层** 可把这个组合应用到板图，点单层旁的准星可以单看一层。需要对照整板时，点 **显示全部**，看完再点 **恢复之前选择**。切到 **板上对象** 还可以单独隐藏器件符号、丝印、焊盘、过孔或走线，也可以按位号隐藏单个器件及其附属标记。

## 从源码构建

### 公开仓库的命令行读取器

在 Mac 上安装 **Xcode Command Line Tools** 和 **Go 1.22+**，从公开仓库根目录执行以下命令。将示例路径替换为自己的图纸或工程路径，解析后的图页、网络和引脚会写入 `design.json`。

```sh
cd Reader
go build -o ../schview-reader .
cd ..
./schview-reader "/path/to/design.dsn" > design.json
```

### 完整本地工程的 macOS 应用

以下命令需要完整本地工程中的 `Makefile`、`Resources/`、`Samples/` 和 `ThirdParty/`。在根目录执行后可打开包含双语界面和 Clay R6 示例的通用应用。主程序和读取器均包含 Intel、Apple Silicon 两种架构，部署目标为 macOS 13。

```sh
make
open build/SchView.app
```

## 支持范围与验证

| 文件格式 | 当前可查看内容 | 已知边界 |
| --- | --- | --- |
| **OrCAD Capture `.DSN`** | 器件、导线、引脚、层次页及外部子图 | 已实测内部格式 `3.2`。旧版格式、复杂总线及 CIS 装配变体覆盖有限；同名后缀的 SPECCTRA 布线文件不在支持范围内。 |
| **Altium `.SchDoc`** | 单页原理图、标注及页内网络 | 已实测二进制 `FileHeader 5.0`。暂不支持 ASCII 格式 SchDoc、总线成员及信号线束。 |
| **Altium `.PrjPcb`** | 按工程清单载入多页原理图并跨页查询 | 已实测平面工程。重复通道层次展开和工程内 Altium PCB 布局尚未覆盖。 |
| **Cadence Allegro `.brd`** | 独立打开板文件，查看分层走线、丝印、器件、焊盘及过孔，按位号、标签或网络搜索定位 | 真实板已验证数据库布局 16.6、17.5。焊盘按放置边界近似，铺铜显示轮廓；字体采用系统字形。仅用于二维只读定位分析。 |

> **网表一致性实测（Clay R6）**  
> 我们把 Clay R6 共 **11 页** 原理图的解析结果，与 OrCAD Capture 导出的独立网表做了逐网比对：**167 个网络、564 个已连接引脚的端点分组全部一致**（仅有一处无导线网络的显示名与 Capture 不同，实际物理连接完全一致）。

格式读取、搜索索引、画布渲染、标签布局和侧栏在 `Sources/SchView` 与 `Reader/internal` 下均有独立源码入口，本地完整仓库可通过 `make test` 运行回归校验。

---

## 合规、代码来源与使用边界

SchView 为独立的原理图与 PCB 查看工具，与 Cadence、Altium 均无隶属、合作或官方认证关系。本文档中提及的产品名称与格式名称仅用于客观说明兼容范围，相关商标及知识产权归各自权利人所有。

| 组成部分 | 来源、许可与合规说明 |
| --- | --- |
| **SchView 应用及读取器** | 开发过程中有 AI 参与。经核查当前仓库中的 Swift、Go 源码与测试代码、构建脚本、依赖项及 macOS 应用包，未发现引入 Cadence 或 Altium 专有源码、SDK 或运行库的证据。 |
| **CFB 容器及部分 OrCAD 记录读取** | 其中 8 个 Go 源文件标明改编自 Agni v0.15.14。上游项目说明其 OrCAD 记录布局参考了 OpenOrCadParser 及 KiCad 的公开格式资料。本项目保留了修改来源说明、Apache 2.0 许可证及上游归属声明（见下方许可全文）。[上游读取器](https://github.com/panyam/agni/tree/v0.15.14/readers/orcad) |
| **Altium 格式参考资料** | SchDoc 的记录结构参考 KiCad 公开的技术说明，网络作用域等工程级设置参考 Altium 官方文档。SchDoc 与 DSN 共用上述 CFB 读取器。[KiCad 格式说明](https://dev-docs.kicad.org/en/import-formats/altium/index.html) · [Altium 工程设置](https://www.altium.com/documentation/altium-designer/accessing-defining-managing-project-options) · [端口连接端定义](https://docs.developer.altium.com/ad-sdk-docs/reference/sch/TPortConnectedEnd/) |
| **Cadence Allegro 板图读取** | 二进制记录分帧改编自 TRACE Boardviewer 的 MIT 许可读取器，固定提交 `4082c45bf2ab58f6ff3edbcfc1272bcf189c2be7`。SchView 以 Go 实现版本分帧，增加分层绘图、文字和搜索映射。格式依据 KiCad 的公开技术说明。许可全文见下方。[上游文件](https://github.com/trace-boardviewer/trace-boardviewer/blob/4082c45bf2ab58f6ff3edbcfc1272bcf189c2be7/src/lib/formats/allegro.ts) · [格式说明](https://dev-docs.kicad.org/en/import-formats/allegro/) · [板坐标单位](https://docs.kicad.org/doxygen/namespaceALLEGRO.html) |
| **Go 运行时与标准库** | 随读取器二进制文件一并分发。下方及应用包均附带 Go 的 BSD 三条款许可证及相关数学例程声明。 |
| **Clay R6 示例** | 原理图出自 Michael Gubbels 的 Clay 硬件项目，示例取自 agni-samples，随附 MIT 许可证及版权声明（见下方许可全文）。[示例来源](https://github.com/panyam/agni-samples/releases/tag/v0.1.22) |

**许可与免责声明**

- SchView 自有部分目前尚未声明对外分发许可证，上述第三方许可证仅适用于各自对应的内容。
- 本次核查仅针对当前版本及已识别的上游来源。AI 参与开发不替代第三方授权，源码层面的核查亦不足以作出无侵权或无法律冲突的保证。

<details>
<summary>Agni 归属声明（NOTICE）与 Apache License 2.0 全文</summary>

```text
Agni
Copyright 2026 Sri Panyam

This product is licensed under the Apache License, Version 2.0 (the "License");
see the LICENSE file in this repository for the full text.

This product includes software developed by Sri Panyam and contributors to
the Agni project.

docsite/static/designs/jetson-power.svg is rendered from the Antmicro baseboard for
Jetson AGX Thor, Copyright (c) 2025-2026 Antmicro, licensed under the Apache License,
Version 2.0. The board's design files are fetched into tools/samples/ and are not
committed here, apart from three small cuts. readers/kicad/testdata/orient-jetson-caps.kicad_sch
and orient-jetson-fet.kicad_sch each keep a few parts of one sheet (USB Debug, PD and Power),
unchanged. examples/cross-probe-project/boards/jetson-cut keeps nineteen parts of those two sheets
with the board's footprints and copper around them, cut by tools/kicadcut, which drops footprint
artwork on the User layers and renames the board's nets to the cut schematic's.
examples/cross-probe-project/boards/jetson-cut-odb/jetson-cut.odb.7z is that cut's board, exported
by kicad-cli as an ODB++ job and packed by 7-Zip. All four are under the same copyright and licence.

internal/geomath/earcut.go ports mapbox's earcut (https://github.com/mapbox/earcut) v3.2.4 to Go,
and internal/geomath/testdata/earcut holds that release's test fixtures and expected.json,
unchanged. Copyright (c) 2026, Mapbox, licensed under the ISC License, whose text is in
internal/geomath/testdata/earcut/LICENSE and at the head of earcut.go.

internal/geomath/testdata/jetson-plane-ring.json is one inner plane fill from kicad-cli's ODB++
export of the same Antmicro Jetson AGX Thor baseboard, as one ring of points in nanometres, under
the same copyright and licence.
```

> 注：上游 `NOTICE` 另提及的 `jetson` 示例及 `earcut` 几何模块未引入 SchView。

```text
                                 Apache License
                           Version 2.0, January 2004
                        http://www.apache.org/licenses/

   TERMS AND CONDITIONS FOR USE, REPRODUCTION, AND DISTRIBUTION

   1. Definitions.

      "License" shall mean the terms and conditions for use, reproduction,
      and distribution as defined by Sections 1 through 9 of this document.

      "Licensor" shall mean the copyright owner or entity authorized by
      the copyright owner that is granting the License.

      "Legal Entity" shall mean the union of the acting entity and all
      other entities that control, are controlled by, or are under common
      control with that entity. For the purposes of this definition,
      "control" means (i) the power, direct or indirect, to cause the
      direction or management of such entity, whether by contract or
      otherwise, or (ii) ownership of fifty percent (50%) or more of the
      outstanding shares, or (iii) beneficial ownership of such entity.

      "You" (or "Your") shall mean an individual or Legal Entity
      exercising permissions granted by this License.

      "Source" form shall mean the preferred form for making modifications,
      including but not limited to software source code, documentation
      source, and configuration files.

      "Object" form shall mean any form resulting from mechanical
      transformation or translation of a Source form, including but
      not limited to compiled object code, generated documentation,
      and conversions to other media types.

      "Work" shall mean the work of authorship, whether in Source or
      Object form, made available under the License, as indicated by a
      copyright notice that is included in or attached to the work
      (an example is provided in the Appendix below).

      "Derivative Works" shall mean any work, whether in Source or Object
      form, that is based on (or derived from) the Work and for which the
      editorial revisions, annotations, elaborations, or other modifications
      represent, as a whole, an original work of authorship. For the purposes
      of this License, Derivative Works shall not include works that remain
      separable from, or merely link (or bind by name) to the interfaces of,
      the Work and Derivative Works thereof.

      "Contribution" shall mean any work of authorship, including
      the original version of the Work and any modifications or additions
      to that Work or Derivative Works thereof, that is intentionally
      submitted to Licensor for inclusion in the Work by the copyright owner
      or by an individual or Legal Entity authorized to submit on behalf of
      the copyright owner. For the purposes of this definition, "submitted"
      means any form of electronic, verbal, or written communication sent
      to the Licensor or its representatives, including but not limited to
      communication on electronic mailing lists, source code control systems,
      and issue tracking systems that are managed by, or on behalf of, the
      Licensor for the purpose of discussing and improving the Work, but
      excluding communication that is conspicuously marked or otherwise
      designated in writing by the copyright owner as "Not a Contribution."

      "Contributor" shall mean Licensor and any individual or Legal Entity
      on behalf of whom a Contribution has been received by Licensor and
      subsequently incorporated within the Work.

   2. Grant of Copyright License. Subject to the terms and conditions of
      this License, each Contributor hereby grants to You a perpetual,
      worldwide, non-exclusive, no-charge, royalty-free, irrevocable
      copyright license to reproduce, prepare Derivative Works of,
      publicly display, publicly perform, sublicense, and distribute the
      Work and such Derivative Works in Source or Object form.

   3. Grant of Patent License. Subject to the terms and conditions of
      this License, each Contributor hereby grants to You a perpetual,
      worldwide, non-exclusive, no-charge, royalty-free, irrevocable
      (except as stated in this section) patent license to make, have made,
      use, offer to sell, sell, import, and otherwise transfer the Work,
      where such license applies only to those patent claims licensable
      by such Contributor that are necessarily infringed by their
      Contribution(s) alone or by combination of their Contribution(s)
      with the Work to which such Contribution(s) was submitted. If You
      institute patent litigation against any entity (including a
      cross-claim or counterclaim in a lawsuit) alleging that the Work
      or a Contribution incorporated within the Work constitutes direct
      or contributory patent infringement, then any patent licenses
      granted to You under this License for that Work shall terminate
      as of the date such litigation is filed.

   4. Redistribution. You may reproduce and distribute copies of the
      Work or Derivative Works thereof in any medium, with or without
      modifications, and in Source or Object form, provided that You
      meet the following conditions:

      (a) You must give any other recipients of the Work or
          Derivative Works a copy of this License; and

      (b) You must cause any modified files to carry prominent notices
          stating that You changed the files; and

      (c) You must retain, in the Source form of any Derivative Works
          that You distribute, all copyright, patent, trademark, and
          attribution notices from the Source form of the Work,
          excluding those notices that do not pertain to any part of
          the Derivative Works; and

      (d) If the Work includes a "NOTICE" text file as part of its
          distribution, then any Derivative Works that You distribute must
          include a readable copy of the attribution notices contained
          within such NOTICE file, excluding those notices that do not
          pertain to any part of the Derivative Works, in at least one
          of the following places: within a NOTICE text file distributed
          as part of the Derivative Works; within the Source form or
          documentation, if provided along with the Derivative Works; or,
          within a display generated by the Derivative Works, if and
          wherever such third-party notices normally appear. The contents
          of the NOTICE file are for informational purposes only and
          do not modify the License. You may add Your own attribution
          notices within Derivative Works that You distribute, alongside
          or as an addendum to the NOTICE text from the Work, provided
          that such additional attribution notices cannot be construed
          as modifying the License.

      You may add Your own copyright statement to Your modifications and
      may provide additional or different license terms and conditions
      for use, reproduction, or distribution of Your modifications, or
      for any such Derivative Works as a whole, provided Your use,
      reproduction, and distribution of the Work otherwise complies with
      the conditions stated in this License.

   5. Submission of Contributions. Unless You explicitly state otherwise,
      any Contribution intentionally submitted for inclusion in the Work
      by You to the Licensor shall be under the terms and conditions of
      this License, without any additional terms or conditions.
      Notwithstanding the above, nothing herein shall supersede or modify
      the terms of any separate license agreement you may have executed
      with Licensor regarding such Contributions.

   6. Trademarks. This License does not grant permission to use the trade
      names, trademarks, service marks, or product names of the Licensor,
      except as required for reasonable and customary use in describing the
      origin of the Work and reproducing the content of the NOTICE file.

   7. Disclaimer of Warranty. Unless required by applicable law or
      agreed to in writing, Licensor provides the Work (and each
      Contributor provides its Contributions) on an "AS IS" BASIS,
      WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or
      implied, including, without limitation, any warranties or conditions
      of TITLE, NON-INFRINGEMENT, MERCHANTABILITY, or FITNESS FOR A
      PARTICULAR PURPOSE. You are solely responsible for determining the
      appropriateness of using or redistributing the Work and assume any
      risks associated with Your exercise of permissions under this License.

   8. Limitation of Liability. In no event and under no legal theory,
      whether in tort (including negligence), contract, or otherwise,
      unless required by applicable law (such as deliberate and grossly
      negligent acts) or agreed to in writing, shall any Contributor be
      liable to You for damages, including any direct, indirect, special,
      incidental, or consequential damages of any character arising as a
      result of this License or out of the use or inability to use the
      Work (including but not limited to damages for loss of goodwill,
      work stoppage, computer failure or malfunction, or any and all
      other commercial damages or losses), even if such Contributor
      has been advised of the possibility of such damages.

   9. Accepting Warranty or Additional Liability. While redistributing
      the Work or Derivative Works thereof, You may choose to offer,
      and charge a fee for, acceptance of support, warranty, indemnity,
      or other liability obligations and/or rights consistent with this
      License. However, in accepting such obligations, You may act only
      on Your own behalf and on Your sole responsibility, not on behalf
      of any other Contributor, and only if You agree to indemnify,
      defend, and hold each Contributor harmless for any liability
      incurred by, or claims asserted against, such Contributor by reason
      of your accepting any such warranty or additional liability.

   END OF TERMS AND CONDITIONS

   APPENDIX: How to apply the Apache License to your work.

      To apply the Apache License to your work, attach the following
      boilerplate notice, with the fields enclosed by brackets "[]"
      replaced with your own identifying information. (Don't include
      the brackets!)  The text should be enclosed in the appropriate
      comment syntax for the file format. We also recommend that a
      file or class name and description of purpose be included on the
      same "printed page" as the copyright notice for easier
      identification within third-party archives.

   Copyright [yyyy] [name of copyright owner]

   Licensed under the Apache License, Version 2.0 (the "License");
   you may not use this file except in compliance with the License.
   You may obtain a copy of the License at

       http://www.apache.org/licenses/LICENSE-2.0

   Unless required by applicable law or agreed to in writing, software
   distributed under the License is distributed on an "AS IS" BASIS,
   WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
   See the License for the specific language governing permissions and
   limitations under the License.
```

</details>

<details>
<summary>TRACE Boardviewer 许可全文</summary>

```text
MIT License

Copyright (c) 2026 TRACE Boardviewer contributors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

</details>

<details>
<summary>Go 运行时与标准库许可及数学例程声明</summary>

```text
Copyright 2009 The Go Authors.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are
met:

   * Redistributions of source code must retain the above copyright
notice, this list of conditions and the following disclaimer.
   * Redistributions in binary form must reproduce the above
copyright notice, this list of conditions and the following disclaimer
in the documentation and/or other materials provided with the
distribution.
   * Neither the name of Google LLC nor the names of its
contributors may be used to endorse or promote products derived from
this software without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
"AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT
OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT
LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
```

```text
Go math package notices

Copyright (C) 1993 by Sun Microsystems, Inc. All rights reserved.

Developed at SunPro, a Sun Microsystems, Inc. business.
Permission to use, copy, modify, and distribute this
software is freely granted, provided that this notice
is preserved.

Cephes Math Library Release 2.8:  June, 2000
Copyright 1984, 1987, 1989, 1992, 2000 by Stephen L. Moshier

The readme file at http://netlib.sandia.gov/cephes/ says:
   Some software in this archive may be from the book _Methods and
Programs for Mathematical Functions_ (Prentice-Hall or Simon & Schuster
International, 1989) or from the Cephes Mathematical Library, a
commercial product. In either event, it is copyrighted by the author.
What you see here may be used freely but it comes with no support or
guarantee.

  The two known misprints in the book are repaired here in the
source listings for the gamma function and the incomplete beta
integral.

  Stephen L. Moshier
  moshier@na-net.ornl.gov
```

</details>

<details>
<summary>Clay R6 示例许可全文</summary>

```text
The MIT License (MIT)

Copyright (c) 2014 Michael Gubbels

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

</details>
