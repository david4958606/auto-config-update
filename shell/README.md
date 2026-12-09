# shell/ —— 纯 bash + awk 的设备 XML 配置补丁库

不依赖 Go/Python，只用 **bash + awk**（兼容 CentOS 6 自带的 bash 4.1 / gawk 3.1）。
把「按 class 找腔室 → 按子 class 个数筛腔室 → 对 Control / Interlock 增删改 class / method / 数据点位」
做成一组可 `source` 的 shell 函数，配置补丁从 YAML 变成可自由使用变量、循环、条件、函数复用的
shell 脚本。

| 文件 | 作用 |
|------|------|
| [acu.sh](acu.sh) | 函数库（`source` 后使用 `acu` 命令或 `acu_*` 函数） |
| [acu.awk](acu.awk) | 行式 XML 解析/编辑内核（由 acu.sh 调用） |
| [test.sh](test.sh) | 自测（夹具在 mktemp 临时目录构造，不依赖仓库 config） |
| [example.sh](example.sh) | 三个需求的完整演示（在配置副本上增删改，打印 diff） |
| [features/pvd-heater-temp-b4-offset.sh](features/pvd-heater-temp-b4-offset.sh) | 把同名 YAML feature 移植成可 `source` 的 shell 函数 / 可直执行脚本的完整示例 |
| [features/pvd-heater-temp-b4-offset-v2.sh](features/pvd-heater-temp-b4-offset-v2.sh) | MX30 现场版：按 Degas / HotAl（三加热器）改 Control 的差值监控，并在 Interlock 片段补 VInterlock / SInterlock 互锁 |
| [features/pressure-too-high-too-hot.sh](features/pressure-too-high-too-hot.sh) | 给含 `PhyHeater` 的腔室在 Interlock 的 `<VInterlocks>` 下补 `PressureTooHighTooHot` 节点、`setTrigger` 判据和 `&SimulatedFlag_*;` 实体 |

```bash
bash shell/test.sh          # 跑自测
bash shell/example.sh       # 演示（默认用仓库 config/config 的临时副本）
```

## 快速开始

```bash
source shell/acu.sh

export ACU_CONFIG=/path/to/config      # 配置根目录（含 Control/、IOBridge/ 等），默认 config
export ACU_MODE=plan                   # plan=只打印不改盘（默认）；apply=落盘
# export ACU_DIFF=1                    # plan 时额外打印 unified diff
```

`ACU_CONFIG` 用绝对路径最省事；`acu ch-file` 返回的也是绝对路径，可直接接着用。

## 1. 按 class 定位腔室

```bash
$ acu ch-by-class PVD
Ch1
Ch2
Ch5
Ch6

$ acu ch-by-class LoadLock
ChA
ChB
LA
LB

$ acu chambers                  # 全部腔室（Control 片段顶层元素标签）
$ acu ch-list                   # TAG CLASS CONTROL_FILE INTERLOCK_FILE
$ acu ch-class Ch1              # PVD
$ acu ch-file Ch1 control       # .../Control/Control_Ch1
$ acu ch-file Ch1 interlock     # .../Control/Interlock_Ch1
```

腔室清单来自 `Control/Control_config.xml` 正文实际引用的 `&Ctrl_...;`（`<!ENTITY>` 只提供文件名，
被注释掉的引用不算，与 Go 工具的 `config.FragmentFiles` 口径一致），按正文引用顺序读取对应片段；
多顶层元素的片段（如 `Control_EFEM` 含 `LightTower`/`LP1`/`LP2`/`LP3`/`ATR`）会展开成多个腔室。
Interlock 片段按同名顶层标签匹配，匹配不到时回退 `Ctrl_X → Intlk_X`（如 `LightTower → Interlock_EFEM`）。

## 2. 按子 class / 子 class 个数定位腔室

```bash
$ acu ch-by-subclass PhyHeater        # 含至少 1 个 class="PhyHeater" 后代的腔室
Ch1 Ch2 Ch5 Ch6 ChC ChD Buffer Transfer

$ acu ch-by-subclass PhyHeater 2      # 恰好 2 个
Ch1 Ch2 Ch5 Ch6

$ acu ch-by-subclass PhyValve 3       # 恰好 3 个
ChA ChB

$ acu ch-count Ch1 PhyHeater          # 单个腔室的个数
2
```

统计范围是**该腔室根元素（顶层标签）之下**的后代，不含根自身；注释里的内容不参与统计。

## 3. 改 Control / Interlock：增删改 class / method / 实体

```bash
CTL=$(acu ch-file Ch1 control)          # 加方法（幂等：同名同值已存在则 no-op）
acu add-method "$CTL" 'path:Ch1/VInterlocks/ChamberAtTemp' setIntlkAlarm 'Alarm,ERROR,...'
acu add-method "$CTL" 'path:Ch1/VInterlocks/ChamberAtTemp' enableModeSwitch     # 标志型自闭合

acu set-method "$CTL" 'path:Ch1/VInterlocks/ChamberAtTemp' setIntlkAlarm '旧值' '新值'
acu del-method "$CTL" 'path:Ch1/VInterlocks/ChamberAtTemp' setTrigger '(/IO/...)'
acu del-method "$CTL" 'path:Ch1/Ped' enableModeSwitch     # 省略值=只删无值（自闭合）方法
acu del-method "$CTL" 'path:Ch1/SomeNode' someMethod '*'  # * = 同名全删

acu set-class  "$CTL" '@VInterlock' VInterlockX     # 改 class（无 class 时自动新增）
acu del-class  "$CTL" 'path:Ch1/SomeNode'           # 删 class 属性
acu add-node   "$CTL" 'path:Ch1' AcuDemoNode AcuDemoClass 'type="instance" alias=""'
acu add-entity "$CTL" 'path:Ch1/VInterlocks/ChamberAtTemp' SimulatedFlag_Ch1
acu del-node   "$CTL" 'path:Ch1/AcuDemoNode'        # 删节点（含子树）

# 数据点位：<NAME type="data" ATTRS...> 下带子元素；空值写成对空标签
acu add-data   "$CTL" 'path:Ch1/Heater1' Heater1TempB4OffsetAI \
    'dataType="D" accessMode="R" simulated="true" alias="/IO/Ch1Exports/HeaterTempB4OffsetAI"' \
    'Bd=' 'Ch=' 'Accuracy=0.01'

# IO 点位（IO/IOBridge 片段里用，IOF=IO 片段文件，如 $ACU_CONFIG/IO/IO_Ch1）：
# <NAME ATTRS...> 下带子元素，不注入 type="data"；
# Bd=auto 沿用同处已有点位板号；尾随 &ENTITY; 渲染成点位内最后一个子节点
acu add-io     "$IOF" 'path:Ch1/IG' OnOffDO \
    'dataType="I" accessMode="RW" simulated="" alias="/IO/Ch1Exports/IG_OnOffDO"' \
    'Bd=auto' 'Ch=4901' 'Min=0' 'Max=1' 'Unit=' '&SimulatedFlag_Ch1;'
```

行为约定：

- **plan/apply**：`ACU_MODE=plan` 只打印 `+`/`-`/`!` 日志不写盘；`apply` 才落盘（原子替换，保留权限位）。
- **退出码**：`0`=有改动，`1`=已是目标/无改动，`2`=出错（找不到文件、anchor 无匹配、解析告警）。
- **幂等**：重复执行零字节改动，可安全重跑。
- **编辑期出错即拒绝提交**：编辑过程中任何 `!`（目标元素与其它内容同行、闭标签不独占一行、插入点越界等）
  都会让本次编辑以 `rc=2` 结束且**不输出 / 不写盘**，不会把部分结果当成成功。
- **外科式**：只改目标行/插入目标行；其余字节（缩进、行尾、实体引用、属性顺序）原样保留。
  方法/节点插入的缩进从同级子节点推断，文件是 CRLF 就写 CRLF，原文件末行没有换行符也保持不加。
- **删除口径**（与 Go `remove-method` 一致）：`del-method` 按「名字 + 值」全等删除；`VALUE` 省略时
  只删无值（自闭合）方法，`VALUE` 写 `*` 表示同名全删。`has-method` 的 `VALUE` 省略则表示「同名即可」。
- **`add-io` 与 `add-data`**：都按点位名（tag）判重、只看 anchor 的**直接子节点**（同名点位在更深层不算已存在，
  同名但属性/子元素不同也判为已存在）；子元素按传入顺序逐行渲染，空值写成对空标签 `<TAG></TAG>`，文本做 XML 转义。
  `add-io` 不注入 `type="data"`；`add-data` 不识别 `&ENTITY;` 尾随参数、`Bd=auto` 也仍按字面量。
- **`Bd=auto`（仅 `add-io`）**：优先沿用 anchor 下已有 IO 点位的 `<Bd>`（直接子节点里首个非空），否则按腔室号推断
  （文件根标签末尾数字，`ChN` → `N*100`），都推不出时渲染 `<Bd></Bd>`；多个 anchor 命中时各自推断。
- **尾随 `&ENTITY;`（仅 `add-io`）**：写成 `&NAME;` 或 `&NAME` 的尾随参数渲染成点位内**最后一个子节点**
  （对应 Go 的 `include-entity`，由调用方直接给实体名，不做 glob 解析）。
- **`add-io` 拒绝的输入（rc=2 且不写盘）**：点位名 / 子元素标签 / 实体名只接受 XML Name 字符；`ATTRS` 必须是
  `name="value"` 赋值且值内无裸 `<`、`>` 或换行（实体引用照写 `&gt;`）；anchor 无匹配；多个命中里任一 anchor
  形态不支持（如与其它内容同行）时**整体拒绝**，不输出部分结果。
- **实体引用**：`add-entity` 在选区末尾追加一行 `&NAME;`（`NAME` 可写成 `&NAME;`），按实体名判重；
  实体须已在 master 中声明。注释/CDATA 内的同名引用不算「已有」。
- **链式可见**：每次调用都重新读盘，所以 `add-node` 之后再 `add-method` / `add-entity` 能看到刚建的节点
  （自闭合节点会被就地展开为成对标签），这正是用 shell 脚本写补丁的好处。

## Setup：Param/Value 成对原语与一致性校验

Setup 文件的参数分两处写：根元素下的 `<Param name=... />` 声明，与 `<Option>` 里对应的
`<Value paramName=...>取值</Value>`。设备按**数组下标**读取这两条并行序列，必须数量一致、逐项同名同序——
`add-setup` / `remove-setup` 就是为此存在的成对原语，`check-setup` 是配套闸门。

```bash
# 成对追加：Param 落在 Param 序列末尾（首个 <Option> 之前），Value 落在该 <Option> 末尾
acu add-setup "$SETUP" '' SourceDCCurrentMax 70 \
    'dataObject=/SETUP/Control/Ch1/Source/SourceDC/CurrentOutputMaxPercent' \
    'type=D' 'min=0' 'max=100' 'units=%' 'accuracy=0.1' 'default=70'

# 插到既有参数之前 / 之后（两侧按同一个基准参数名同步定位，before 优先）
acu add-setup "$SETUP" '' NewParam 1 'type=I' 'before=MagnetRotateSpeed'
acu add-setup "$SETUP" '' NewParam 1 'type=I' 'after=MagnetRotateSpeed'

# 成对删除（两侧各自独立匹配，有几处删几处）
acu remove-setup "$SETUP" '' SourceDCCurrentMax

# 一致性校验：0=通过 1=发现问题 2=出错
acu check-setup "$SETUP"
acu check-setup-config          # 批量校验 $ACU_CONFIG/Setup/*.xml
```

`add-setup` 的参数约定：

- `PARAM`：`<Param name>` 与 `<Value paramName>`，同时是判重键（必填，只接受 XML Name 字符）。
- `VALUE`：`<Value>` 的文本；省略或空串 → 成对空标签 `<Value paramName="X"></Value>`。
- `key=value`：`<Param>` 的属性，**书写顺序任意**——规范键（`dataObject` / `type` / `min` / `max` /
  `maxLength` / `descriptorList` / `units` / `accuracy` / `default`）自动按设备 Setup 的规范顺序输出，
  其余按键的书写顺序追加；同名规范键以最后一个为准；属性值做 XML 转义（`&` `<` `>` `"`）。
  不接受 `name`（由 `PARAM` 决定）。
- `before=NAME` / `after=NAME`：定位基准是**参数名**（不是选择器），同时作用于两侧；基准在某侧找不到时
  退化为序列末尾并以 `!` 告警。
- `SELECTOR` 省略或传 `''` = 文件根元素；**必须恰好命中 1 个 anchor**，命中多个即 `rc=2` 拒绝。

行为约定：

- **两侧各自判重、只补缺失的一侧**：Param 已存在但 Value 缺失 → 只加 Value（反之亦然）；二次执行零字节改动。
- **找不到 `<Option>`**：只追加 `<Param>` 并以 `!` 告警（与 Go 一致）。
- **anchor 下有多个 `<Option>`**：整体拒绝（`rc=2`）。Go 只改首个 `<Option>`，会让 Param/Value 按下标错位并被
  它自己的 `setupcheck` 拦下；shell 直接拒绝更安全。
- **校验口径**与 Go `internal/setupcheck` 完全一致：`count` / `orphan-param` / `orphan-value` /
  `duplicate-param` / `duplicate-value` / `index` / `attr-name` / `attr-missing`，全部按 error 计，
  输出 `<文件>: [<kind>] <描述>`。
- **shell 没有 apply 期自检闸门**：Go 的 `apply` 会在写盘后跑 `setupcheck` 并以非零退出码拦截；shell 需要调用方
  在 apply 之后显式执行 `acu check-setup-config`（建议写进现场脚本的收尾步骤）。

## 选择器（SELECTOR）

| 写法 | 含义 |
|------|------|
| `""` / `.` / `/` | 文件根元素（多顶层片段文件 = 每个顶层元素） |
| `TAG` | 任意深度的同名标签 |
| `@CLASS` | 任意深度、`class` 等于 CLASS 的元素 |
| `tag:TAG` / `class:CLASS` / `type:TYPE` | 同上，写法更显式 |
| `path:A/B/@C` | 从根开始的**结构路径**：tag 段匹配标签，`@` 段匹配 class，逐层直接子节点 |

示例：`path:Ch1/VInterlocks/ChamberAtTemp`、`@VInterlock`、`path:Ch1/Ped`。

## 查询输出格式

```bash
$ acu nodes "$CTL" 'path:Ch1/VInterlocks/ChamberAtTemp'
14  17  2           ChamberAtTemp  VInterlock  instance  0
#   起止行 深度 缩进 标签          class       type      自闭合  文本

$ acu methods "$CTL" 'path:Ch1/VInterlocks/ChamberAtTemp'
setTrigger      (...)   15
# 方法名        值      行号

$ acu has-method "$CTL" 'path:Ch1/VInterlocks/ChamberAtTemp' setIntlkAlarm
# 存在→打印并返回 0；不存在→返回 1（适合 if 判断）
```

`acu nodes FILE`（不带选择器）列出全部元素；`acu methods FILE`（不带选择器）列出全部方法。

## 现场批量改：按腔室循环

```bash
source shell/acu.sh
export ACU_CONFIG=/opt/site/config ACU_MODE=plan   # 先 plan 看日志

for ch in $(acu ch-by-subclass PhyHeater 3); do
    ctl=$(acu ch-file "$ch" control) || continue
    il=$(acu ch-file "$ch" interlock 2>/dev/null) || il=

    acu add-method "$ctl" "path:$ch" setChamberMode enable
    [ -n "$il" ] && acu add-method "$il" "path:$ch/VInterlocks/ChamberAtTemp" setDemo x
done
# 确认无误后：export ACU_MODE=apply，再跑一遍
```

## 把 feature YAML 移植成 shell 脚本

[features/pvd-heater-temp-b4-offset.sh](features/pvd-heater-temp-b4-offset.sh) 是
`features/pvd-heater-temp-b4-offset.yaml` 的逐语义移植，可直接当模板。它既可以 `source` 后当函数用，
也可以直接执行。

**函数方式（适合统一入口）**：

```bash
source shell/features/pvd-heater-temp-b4-offset.sh     # 也可 source 同名无扩展名软链接
pvd_heater_temp_b4_offset /path/to/config              # 默认 plan
pvd_heater_temp_b4_offset /path/to/config apply        # 指定 apply
ACU_MODE=apply pvd_heater_temp_b4_offset /path/to/config
```

- 参数：`[$1=配置目录] [$2=plan|apply]`，缺省分别取 `ACU_CONFIG` / `ACU_MODE`。
- `source` 时**只定义函数**，不执行任何动作；函数内部自行加载 `../acu.sh`，不需要事先 source。
- 函数在**子 shell** 中执行，不修改调用方的 `ACU_CONFIG` / `ACU_MODE` / cwd，函数体的临时变量也
  随子 shell 消失；`source` 只多一个内部变量 `_PVD_HEATER_B4_ACU`（库的绝对路径）。
  所以一个入口里可以依次处理多个配置目录。
- 返回码：`0`=有改动，`1`=已是目标/无改动，`2`=出错。

**直接执行**：

```bash
bash shell/features/pvd-heater-temp-b4-offset.sh /path/to/config              # plan
ACU_MODE=apply bash shell/features/pvd-heater-temp-b4-offset.sh /path/to/config
```

YAML 原语到 shell 的对应关系：

| YAML | shell |
|------|-------|
| `anchor: /Control/{PVD}/{PhyHeater}` | `acu ch-by-class PVD` + `_heater_parent` 定位父级后 `acu nodes "$ctl" "$parent/@PhyHeater"` |
| `where: { tag-glob: Heater1 }` | 循环里 `case $h in Heater1)` |
| `require: exist / non-exist` | `acu nodes "$ctl" "$parent/Heater2"` 判空（父级同上；平铺/嵌套各一条路径） |
| `add-data` | `acu add-data`（`Bd=` 这类空值生成 `<Bd></Bd>`） |
| `add-method` | `acu add-method` |
| `set-text` + `add-method`（已有改值、缺失补建） | `acu has-method` 分支：有→`acu set-method`，无→`acu add-method` |

脚本对单/双加热器、已有/缺失 `setPedTempVp`、自闭合 `PhyHeater` 三种状态都与 Go 工具
`apply` 的结果逐字节一致；现场先在配置副本上 plan、确认后再 apply。

注意：Go 的 `set-text` 会搜索整个子树，而 shell 的 `has-method` / `set-method` 只作用于 anchor 的
直接子方法。现场 `setPedTempVp` 都是腔室根的直接子节点，脚本按这一约定实现；`where` 里的
`tag-glob: Heater1` 是字面量，脚本用 `case` 精确匹配。

[features/pressure-too-high-too-hot.sh](features/pressure-too-high-too-hot.sh) 是按同一模板写的
现场示例：遍历含 `class="PhyHeater"` 的腔室，在 `Interlock_*` 的 `<VInterlocks>` 下补
`<PressureTooHighTooHot class="VInterlock" type="instance">` 和判据
`((/IO/<CH>Exports/IG_PressureAI > 10.0)&&(/IO/<CH>/Plc/PedTemperatureAI > 100.0))`。
它补节点、`setTrigger` 和 `&SimulatedFlag_*;` 实体（优先 `SimulatedFlag_<CH>`，未声明时回退
`SimulatedFlag_Platform`）；`setIntlkAlarm`、`acceptUnknown`、关阀动作等现场相关方法需按实际点位
继续 `acu add-method`。plan 下会打印将要新增的节点、判据与实体（`ACU_DIFF=1` 时附 diff），
apply 后重跑零字节改动。

[features/pvd-heater-temp-b4-offset-v2.sh](features/pvd-heater-temp-b4-offset-v2.sh) 是针对 MX30
的现场版本：先给 Degas（单 `PhyHeater`）和 HotAl（`FuncHeater` 下三个 `PhyHeater`）补差值监控
方法/数据点位，再补两类互锁：
`<VInterlocks>` 下补 `PressureTooHighTooHot`（HotAl 用 `IG_PressureAI > 10.0` 且
`Plc_ESCOuterTempAI > 100.0`，Degas 用 `IG_PressureAI > 550.0` 且
`/IO/Platform/Plc/<CH>/HeaterTcAI > 100.0`，并补齐关阀、关灯、关加热器和加热器复位动作）；
`<SInterlocks>` 下补 Degas 的 `OpenFastVentVlv` / `OpenSlowVentVlv` / `HeaterOn` 和 HotAl 的
`OpenV41` / `OpenV42` / `HeaterOn`（`setTrigger` + `createCheckerAlarm` / `addChecker`）。
plan 下互锁在片段副本上按 apply 模拟（新增节点对后续方法可见），不改真实文件；重复执行零字节改动。
已存在不同 `setTrigger` / `setIntlkAlarm` / `acceptUnknown` 时保留现场值；SInterlock 的
`createCheckerAlarm` / `addChecker` 按报警名判重，同名条目保留现场值，只补缺失项。
互锁按 `<TAG>:<子类型>` 组织，新增互锁只需在 `_interlock_meta`（容器 / class / TAG / 节点属性 /
单值方法名单）和 `_interlock_body`（方法清单）各加一个分支，再在腔室分支里调用 `_add_interlock`。

## 实现要点

- `acu.awk` 把文件扫成元素表（起止行/深度/缩进/标签/class/type/是否自闭合/文本），
  按行区间编辑；注释块（可跨行）、`<![CDATA[...]]>` 段（可跨行，整段跳过）、`&实体;` 引用、
  单行成对标签、自闭合标签都按原样处理。CDATA 段与 Go 的 `xmldoc` 口径一致：按 `]]>` 精确结束，
  段内节点不建树、不参与 class 统计，master 正文里被 CDATA 包住的 `&Ctrl_...;` 引用也不算。
- 编辑时先做判重（同名方法、同 tag 节点、同 class 值），已是目标即 `-` no-op。
- 元素表额外保存每个元素的**原始属性串**，供 Setup 原语按 `name` / `paramName` 判重，以及校验器识别
  身份属性名大小写写错（`paramname` / `Name`）与属性缺失。
- 处理指令 `<?...?>` 与 `<!DOCTYPE ... [ ... ]>`（可跨行，按引号与方括号深度定位结束）整段跳过、不建树，
  未闭合会明确报错——现场 Setup 文件常带 XML 声明与 DOCTYPE，此前会被判成“开标签跨行”而拒绝一切编辑。
- 解析阶段发现异常（开标签跨行、闭标签不匹配、文件结束未闭合、CDATA 未闭合）会打印 `!` 并**拒绝写盘**。
- `acu check-config` 可批量校验全部 Control/Interlock 片段的可解析性（本仓库现场夹具：28 个片段 0 告警，约 0.3 s）。

## 限制（当前版本）

1. 只支持 **pretty-print** 配置：一个元素占一行、开标签不跨行、方法值单行。现场配置符合；
   如果以后出现跨行开标签，会明确报错而不是误改。`<![CDATA[...]]>` 段例外：可跨行，按注释整段
   跳过（只读容错；本库不生成 CDATA，`wrap` 原语尚未实现）。
2. 属性值里不能有裸 `>`（现场表达式都写成 `&gt;`）。
3. 目前覆盖 `method` / `class` / 普通节点 / 数据点位 / IO 点位 / 实体引用 / Setup 参数对的增删改与定位；
   尚未实现 `set-text`（通用文本）、`add-recipe`、`wrap`、`uncomment`、`add-xml` 等更复杂原语（可按同样方式继续加）。
   `add-io` 总是追加到 anchor 末尾，没有 Go 的 `before`/`after` 相对定位，也不解析 `include-entity` 的 glob。
4. 编辑执行就地读改写；不提供事务回滚，建议在配置副本上先 plan、再用版本控制/备份兜底。
5. 依赖 bash ≥ 4.1、POSIX awk（本仓库夹具用 gawk 5.3 验证；脚本未用 gawk 扩展，CentOS 6 的
   gawk 3.1 可用）。不需要 sed/grep 也能工作。

## 与现有 Go 工具的关系

Go 工具（`auto-config-update`）仍可作为**验证 oracle**。已用本仓库现场夹具做过对照，
以下场景 shell 库与 Go 工具 `apply` 后的文件**逐字节一致**：

| 场景 | Go 原语 | shell 命令 |
|------|---------|-----------|
| 腔室根加有值方法 | `add-method` | `acu add-method` |
| Interlock 节点加方法 | `add-method` | `acu add-method` |
| 删有值方法 | `remove-method` | `acu del-method NAME VALUE` |
| 新建带 class 的节点 | `add-node` | `acu add-node` |
| 新建数据点位（type="data" + 子元素） | `add-data` | `acu add-data` |
| 新建 IO 点位（attrs + 子元素 + 实体） | `add-io` | `acu add-io`（未做逐字节对照，见下） |
| 改方法值 | `set-text` | `acu set-method` |
| Setup 成对追加（含 before/after、只补缺失一侧、无 Option 告警） | `add-setup` | `acu add-setup` |
| Setup 成对删除 | `remove-setup` | `acu remove-setup` |
| Setup 一致性校验 | `check`（`setupcheck`） | `acu check-setup` / `acu check-setup-config` |

其中 `add-io` 按 Go 的同一语义实现（判重键、子元素顺序、空值成对标签、`Bd=auto` 推断、实体引用位置），
但仓库不含现场 `config/`，**尚未做与 Go `apply` 的逐字节差分对照**，只有本库自测覆盖；`add-data` 的
`Bd=auto`/实体条目与 Go 的差异见上文行为约定。

`add-setup` / `remove-setup` / `check-setup` 已用 13 个临时夹具场景与 Go `apply` 做过逐字节差分（基础追加、
`before`、`after`、只缺 Param、只缺 Value、无 `<Option>`、空 value、attrs 覆盖与规范外属性顺序、文本/属性转义、
基准缺失退化、带 XML 声明与 DOCTYPE、CRLF），全部一致；校验器输出与 Go `check` 在 7 个夹具上逐条一致。

库本身不读取 YAML、不调用 Go 二进制。
