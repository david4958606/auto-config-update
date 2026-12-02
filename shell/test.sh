#!/usr/bin/env bash
# shell/acu.sh 自测：不依赖仓库 config/，全部夹具在 mktemp 临时目录里构造。
# 运行：bash shell/test.sh
set -u

HERE=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
REPO=$(dirname "$HERE")
# shellcheck source=acu.sh
source "$HERE/acu.sh"

TMP=$(mktemp -d) || exit 1
trap 'rm -rf "$TMP"' EXIT
PASS=0
FAIL=0

ok()   { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
bad()  { FAIL=$((FAIL + 1)); printf '  FAIL %s\n' "$1"; }
eq()   { [ "$2" = "$3" ] && ok "$1" || bad "$1（期望 [$3]，实际 [$2]）"; }
rc_is(){ [ "$2" = "$3" ] && ok "$1" || bad "$1（期望 rc=$3，实际 rc=$2）"; }
grep_has() { grep -q -- "$2" "$3" && ok "$1" || bad "$1（$3 里没有 $2）"; }
grep_not() { grep -q -- "$2" "$3" && bad "$1（$3 里不该有 $2）" || ok "$1"; }
same() { cmp -s "$2" "$3" && ok "$1" || bad "$1（文件有改动）"; }

# ---------- 夹具 ----------
build_config() {
    local dir=$1
    mkdir -p "$dir/Control"
    cat >"$dir/Control/Control_config.xml" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE Control[
<!ENTITY Ctrl_Ch1 SYSTEM "./Control_Ch1">
<!ENTITY Ctrl_ChA SYSTEM "./Control_ChA">
<!ENTITY Ctrl_Buffer SYSTEM "./Control_Buffer">
<!ENTITY Intlk_Ch1 SYSTEM "./Interlock_Ch1">
<!ENTITY Intlk_ChA SYSTEM "./Interlock_ChA">
]>
<Control>
    &Ctrl_Ch1;
    &Ctrl_ChA;
    &Ctrl_Buffer;
    &Intlk_Ch1;
    &Intlk_ChA;
</Control>
EOF
    cat >"$dir/Control/Control_Ch1" <<'EOF'
<Ch1 class="PVD" type="instance" alias="/Control/Ch1Exports/Ch1">
    &SimulatedFlag_Ch1;
    <CompensParamCalculator class="CompensParamCalculator" type="instance" alias="">
        <addProcTypes type="method">Al</addProcTypes>
        <addProcTypes type="method">AlO</addProcTypes>
    </CompensParamCalculator>
    <Heater1 class="PhyHeater" type="instance" alias="/Control/Ch1Exports/Heater1">
        <setTemp type="method">300</setTemp>
    </Heater1>
    <Heater2 class="PhyHeater" type="instance" alias="">
        <setTemp type="method">300</setTemp>
    </Heater2>
    <VInterlocks>
        <ChamberAtTemp class="VInterlock" type="instance" alias="">
            <setTrigger type="method">(/IO/Ch1/Plc/StatusDI != Normal)</setTrigger>
            <setIntlkAlarm type="method">Alarm,ERROR,Ch1 chamber temperature is over 96 centigrade.</setIntlkAlarm>
        </ChamberAtTemp>
    </VInterlocks>
    <Ped class="PhyChuck" type="instance" alias=""/>
</Ch1>
EOF
    cat >"$dir/Control/Control_ChA" <<'EOF'
<ChA type="instance" class="LoadLock" alias="/Control/ChAExports/ChA">
    <Heater1 class="PhyHeater" type="instance" alias="/Control/ChAExports/Heater1">
        <setTemp type="method">80</setTemp>
    </Heater1>
</ChA>
EOF
    cat >"$dir/Control/Control_Buffer" <<'EOF'
<Buffer type="instance" class="TransferChamber" alias="/Control/BufferExports/Buffer">
    <Heater1 class="PhyHeater" type="instance" alias=""/>
    <Heater2 class="PhyHeater" type="instance" alias=""/>
    <Heater3 class="PhyHeater" type="instance" alias=""/>
</Buffer>
EOF
    cat >"$dir/Control/Interlock_Ch1" <<'EOF'
<Ch1>
    <VInterlocks>
        <DevicenetPLC class="VInterlock" type="instance" alias="">
            <setTrigger type="method">x</setTrigger>
            <setIntlkAlarm type="method">old</setIntlkAlarm>
        </DevicenetPLC>
    </VInterlocks>
</Ch1>
EOF
    cat >"$dir/Control/Interlock_ChA" <<'EOF'
<ChA>
    <VInterlocks>
        <DevicenetPLC class="VInterlock" type="instance" alias="">
            <setTrigger type="method">y</setTrigger>
        </DevicenetPLC>
    </VInterlocks>
</ChA>
EOF
}

CFG=$TMP/config
build_config "$CFG"
export ACU_CONFIG=$CFG

echo '== 1. 腔室/class 查询'
eq 'chambers' "$(acu chambers | tr '\n' ' ')" 'Ch1 ChA Buffer '
eq 'ch-by-class PVD' "$(acu ch-by-class PVD)" 'Ch1'
eq 'ch-by-class LoadLock' "$(acu ch-by-class LoadLock)" 'ChA'
eq 'ch-class ChA' "$(acu ch-class ChA)" 'LoadLock'
eq 'ch-count Ch1 PhyHeater' "$(acu ch-count Ch1 PhyHeater)" '2'
# 只认 master 正文实际引用的实体：注释掉 &Ctrl_ChA; 后 ChA 不再算腔室（与 Go 一致）
NOREF=$TMP/noref
cp -r "$CFG" "$NOREF"
sed -i 's/^    &Ctrl_ChA;$/    <!-- \&Ctrl_ChA; -->/' "$NOREF/Control/Control_config.xml"
eq '注释掉的实体不算腔室' "$(ACU_CONFIG=$NOREF acu chambers | tr '\n' ' ')" 'Ch1 Buffer '
eq '注释掉的腔室不参与按 class 定位' "$(ACU_CONFIG=$NOREF acu ch-by-class LoadLock)" ''

echo '== 2. 子 class 数量定位'
eq 'ch-by-subclass PhyHeater（至少 1 个）' "$(acu ch-by-subclass PhyHeater | tr '\n' ' ')" 'Ch1 ChA Buffer '
eq 'ch-by-subclass PhyHeater 3（恰好 3 个）' "$(acu ch-by-subclass PhyHeater 3)" 'Buffer'
eq 'ch-by-subclass PhyHeater 2（恰好 2 个）' "$(acu ch-by-subclass PhyHeater 2)" 'Ch1'
eq 'ch-by-subclass PhyHeater 1（恰好 1 个）' "$(acu ch-by-subclass PhyHeater 1)" 'ChA'
eq 'ch-by-subclass PhyHeater 9（无匹配）' "$(acu ch-by-subclass PhyHeater 9)" ''

echo '== 3. 片段文件定位'
CTL=$(acu ch-file Ch1 control) || true
IL=$(acu ch-file Ch1 interlock) || true
[ -f "$CTL" ] && ok "ch-file Ch1 control → $CTL" || bad "ch-file Ch1 control"
[ -f "$IL" ] && ok "ch-file Ch1 interlock → $IL" || bad "ch-file Ch1 interlock"
acu ch-file Buffer interlock >/dev/null 2>&1
rc_is 'ch-file Buffer interlock（无）返回非 0' "$?" '2'

echo '== 4. 方法查询'
eq 'methods 全文件条数' "$(acu methods "$CTL" | wc -l | tr -d ' ')" '6'
eq 'methods 指定 anchor 条数' "$(acu methods "$CTL" 'path:Ch1/VInterlocks/ChamberAtTemp' | wc -l | tr -d ' ')" '2'
acu has-method "$CTL" 'path:Ch1/VInterlocks/ChamberAtTemp' setIntlkAlarm
rc_is 'has-method 命中返回 0' "$?" '0'
acu has-method "$CTL" 'path:Ch1/VInterlocks/ChamberAtTemp' noSuchMethod
rc_is 'has-method 未命中返回 1' "$?" '1'

echo '== 5. add-method：plan 不落盘'
cp "$CTL" "$TMP/ctl.bak"
ACU_MODE=plan acu add-method "$CTL" 'path:Ch1/VInterlocks/ChamberAtTemp' testMethod 'a >= b && c' 2>"$TMP/log"
rc_is 'plan 模式 rc=0（有改动）' "$?" '0'
same 'plan 模式不改文件' "$CTL" "$TMP/ctl.bak"
grep_has 'plan 日志有 +' '+' "$TMP/log"

echo '== 6. add-method：apply + 幂等'
ACU_MODE=apply acu add-method "$CTL" 'path:Ch1/VInterlocks/ChamberAtTemp' testMethod 'a >= b && c'
rc_is 'apply rc=0' "$?" '0'
grep_has '方法已写入' 'testMethod' "$CTL"
grep_has 'XML 转义正确' 'a &gt;= b &amp;&amp; c' "$CTL"
grep_has '缩进沿用子节点' '^            <testMethod' "$CTL"
cp "$CTL" "$TMP/ctl.after"
ACU_MODE=apply acu add-method "$CTL" 'path:Ch1/VInterlocks/ChamberAtTemp' testMethod 'a >= b && c' 2>/dev/null
rc_is '二次 add-method rc=1（无改动）' "$?" '1'
same '二次 add-method 零字节改动' "$CTL" "$TMP/ctl.after"

echo '== 7. add-method：自闭合节点局部展开'
ACU_MODE=apply acu add-method "$CTL" 'path:Ch1/Ped' setCurPosVp '/IO/Ch1/Ped/CurPosDI'
rc_is '自闭合节点加方法 rc=0' "$?" '0'
grep_has 'Ped 展开为成对标签' '^    </Ped>$' "$CTL"
grep_has '子方法缩进正确' '^        <setCurPosVp' "$CTL"
grep_has '开标签保留原属性' '<Ped class="PhyChuck" type="instance" alias="">' "$CTL"
ACU_MODE=apply acu add-method "$CTL" 'path:Ch1/Ped' enableModeSwitch 2>/dev/null
grep_has '标志型方法自闭合' '<enableModeSwitch type="method"/>' "$CTL"

echo '== 8. set-method / del-method'
ACU_MODE=apply acu set-method "$CTL" 'path:Ch1/VInterlocks/ChamberAtTemp' setIntlkAlarm \
    'Alarm,ERROR,Ch1 chamber temperature is over 96 centigrade.' \
    'Alarm,NOTICE,Ch1 chamber temperature is over 96 centigrade.'
rc_is 'set-method rc=0' "$?" '0'
grep_has '方法值已改' 'Alarm,NOTICE,Ch1 chamber temperature' "$CTL"
ACU_MODE=apply acu set-method "$CTL" 'path:Ch1/VInterlocks/ChamberAtTemp' setIntlkAlarm 'not-the-old' 'x' 2>/dev/null
rc_is 'old 不匹配 → rc=1' "$?" '1'
ACU_MODE=apply acu del-method "$CTL" 'path:Ch1/VInterlocks/ChamberAtTemp' setTrigger \
    '(/IO/Ch1/Plc/StatusDI != Normal)'
rc_is 'del-method rc=0' "$?" '0'
grep_not '方法已删除' 'setTrigger' "$CTL"
ACU_MODE=apply acu del-method "$CTL" 'path:Ch1/VInterlocks/ChamberAtTemp' setTrigger \
    '(/IO/Ch1/Plc/StatusDI != Normal)' 2>/dev/null
rc_is '二次 del-method rc=1' "$?" '1'
ACU_MODE=apply acu del-method "$CTL" 'path:Ch1/Ped' enableModeSwitch 2>/dev/null
rc_is '省略 VALUE 只删无值方法' "$?" '0'
grep_not '标志型方法已删除' 'enableModeSwitch' "$CTL"
ACU_MODE=apply acu del-method "$CTL" 'path:Ch1/CompensParamCalculator' addProcTypes '*' 2>/dev/null
rc_is 'VALUE=* 删除同名全部' "$?" '0'
grep_not '同名方法全部删除' 'addProcTypes' "$CTL"

echo '== 9. class 增删改'
ACU_MODE=apply acu set-class "$IL" '@VInterlock' 'VInterlockDemo'
rc_is 'set-class rc=0' "$?" '0'
grep_has 'class 已改' 'class="VInterlockDemo"' "$IL"
grep_not '旧 class 不残留' 'class="VInterlock"' "$IL"
ACU_MODE=apply acu set-class "$IL" '@VInterlockDemo' 'VInterlock' >/dev/null 2>&1
grep_has 'class 可改回' 'class="VInterlock"' "$IL"
CHAF=$(acu ch-file ChA control)
ACU_MODE=apply acu del-class "$CHAF" 'path:ChA'
rc_is 'del-class rc=0' "$?" '0'
grep_has 'class 属性已删' '^<ChA type="instance" alias=' "$CHAF"
ACU_MODE=apply acu del-class "$CHAF" 'path:ChA' 2>/dev/null
rc_is '二次 del-class rc=1' "$?" '1'
ACU_MODE=apply acu set-class "$CHAF" 'path:ChA' 'LoadLock'
grep_has '无 class 时新增 class' 'class="LoadLock"' "$CHAF"
grep_has '新增 class 插在开标签末尾' '^<ChA type="instance" alias="/Control/ChAExports/ChA" class="LoadLock">' "$CHAF"

echo '== 10. add-node / del-node'
ACU_MODE=apply acu add-node "$CTL" 'path:Ch1/VInterlocks' Foo Bar 'type="instance" alias=""'
rc_is 'add-node rc=0' "$?" '0'
grep_has '节点已插入' '<Foo class="Bar" type="instance" alias=""/>' "$CTL"
cp "$CTL" "$TMP/ctl.node"
ACU_MODE=apply acu add-node "$CTL" 'path:Ch1/VInterlocks' Foo Bar 'type="instance" alias=""' 2>/dev/null
rc_is '二次 add-node rc=1' "$?" '1'
same '二次 add-node 零字节改动' "$CTL" "$TMP/ctl.node"
ACU_MODE=apply acu add-method "$CTL" 'path:Ch1/VInterlocks/Foo' doSomething x
grep_has 'add-node 后可 add-method（自闭合展开）' '<doSomething type="method">x</doSomething>' "$CTL"
ACU_MODE=apply acu del-node "$CTL" 'path:Ch1/VInterlocks/Foo'
rc_is 'del-node rc=0' "$?" '0'
grep_not '节点含子树已删除' 'Foo' "$CTL"

echo '== 10.1 add-entity：实体引用（SimulatedFlag_*）'
ENT=$TMP/entity.xml
cat >"$ENT" <<'EOF'
<R>
    <A class="X" type="instance">
        <!-- &SimulatedFlag_Ch1; -->
        <![CDATA[ &SimulatedFlag_Ch1; ]]>
        <m type="method">v</m>
    </A>
    <B class="Y" type="instance"/>
    <C class="Z" type="instance"></C>
</R>
EOF
ACU_MODE=apply acu add-entity "$ENT" 'path:R/A' SimulatedFlag_Ch1
rc_is 'add-entity 成对节点 rc=0' "$?" '0'
grep_has '实体引用已写入' '&SimulatedFlag_Ch1;' "$ENT"
grep_has '实体缩进沿用子节点' '^        &SimulatedFlag_Ch1;$' "$ENT"
cp "$ENT" "$TMP/entity.after"
ACU_MODE=apply acu add-entity "$ENT" 'path:R/A' '&SimulatedFlag_Ch1;' >/dev/null 2>&1
rc_is '二次 add-entity rc=1' "$?" '1'
same '二次 add-entity 零字节改动' "$ENT" "$TMP/entity.after"
ACU_MODE=apply acu add-entity "$ENT" 'path:R/B' SimulatedFlag_Ch1 >/dev/null 2>&1
rc_is '自闭合节点 add-entity rc=0' "$?" '0'
grep_has '自闭合节点已展开' '^    </B>$' "$ENT"
grep_has '自闭合节点内实体缩进 +4' '^        &SimulatedFlag_Ch1;$' "$ENT"
ACU_MODE=apply acu add-entity "$ENT" 'path:R/C' SimulatedFlag_Ch1 >/dev/null 2>&1
rc_is '同行成对节点 add-entity rc=0' "$?" '0'
grep_has '同行成对节点已展开' '^    </C>$' "$ENT"
cp "$ENT" "$TMP/entity.invalid"
ACU_MODE=apply acu add-entity "$ENT" 'path:R/A' 'bad name' >/dev/null 2>&1
rc_is '非法实体名 rc=2' "$?" '2'
same '非法实体名不改文件' "$ENT" "$TMP/entity.invalid"

echo '== 11. add-data：数据点位（type="data" + 子元素）'
CTL=$(acu ch-file Ch1 control)
ACU_MODE=apply acu add-data "$CTL" 'path:Ch1/Heater1' DemoB4AI \
    'dataType="D" accessMode="R" simulated="true" alias="/IO/Ch1Exports/DemoB4AI"' \
    'Bd=' 'Ch=' 'Accuracy=0.01'
rc_is 'add-data rc=0' "$?" '0'
grep_has '首属性 type="data"' '<DemoB4AI type="data" dataType="D"' "$CTL"
grep_has '空子元素渲染成对标签' '<Bd></Bd>' "$CTL"
grep_has '有值子元素' '<Accuracy>0.01</Accuracy>' "$CTL"
grep_has '子元素缩进 +4' '^            <Bd></Bd>$' "$CTL"
cp "$CTL" "$TMP/ctl.data"
ACU_MODE=apply acu add-data "$CTL" 'path:Ch1/Heater1' DemoB4AI \
    'dataType="D" accessMode="R" simulated="true" alias="/IO/Ch1Exports/DemoB4AI"' \
    'Bd=' 'Ch=' 'Accuracy=0.01' 2>/dev/null
rc_is '二次 add-data rc=1' "$?" '1'
same '二次 add-data 零字节改动' "$CTL" "$TMP/ctl.data"
# 末行没有换行符的文件，写回后也不能凭空补一个换行
NOEOL=$TMP/noeol
head -c -1 "$CTL" >"$NOEOL"
ACU_MODE=apply acu add-method "$NOEOL" 'path:Ch1/Heater1' noeolMethod x >/dev/null 2>&1
rc_is '末行无换行文件可编辑' "$?" '0'
[ -n "$(tail -c 1 -- "$NOEOL")" ] && ok '末行仍无换行符' || bad '末行被补了换行符'
grep_has '末行无换行文件内容正确' '<noeolMethod type="method">x</noeolMethod>' "$NOEOL"

echo '== 12. feature 移植：pvd-heater-temp-b4-offset.sh'
FEAT1=$TMP/feat1
cp -r "$CFG" "$FEAT1"
ACU_MODE=apply bash "$HERE/features/pvd-heater-temp-b4-offset.sh" "$FEAT1" >/dev/null 2>&1
rc_is '双加热器分支 rc=0' "$?" '0'
grep_has 'Heater1 数据点位' 'Heater1TempB4OffsetAI' "$FEAT1/Control/Control_Ch1"
grep_has 'Heater1 外温监控' 'PedOuterTempAI' "$FEAT1/Control/Control_Ch1"
grep_has 'Heater2 内温监控' 'PedInnerTempAI' "$FEAT1/Control/Control_Ch1"
grep_has 'setPedTempVp 指向 Heater1 alias' \
    'setPedTempVp type="method">/IO/Ch1Exports/Heater1TempB4OffsetAI' "$FEAT1/Control/Control_Ch1"
cp "$FEAT1/Control/Control_Ch1" "$TMP/feat1.ctl"
ACU_MODE=apply bash "$HERE/features/pvd-heater-temp-b4-offset.sh" "$FEAT1" >/dev/null 2>&1
rc_is '双加热器二次执行 rc=1' "$?" '1'
same '双加热器二次执行零字节改动' "$FEAT1/Control/Control_Ch1" "$TMP/feat1.ctl"

FEAT2=$TMP/feat2
cp -r "$CFG" "$FEAT2"
ACU_CONFIG=$FEAT2 ACU_MODE=apply acu del-node "$FEAT2/Control/Control_Ch1" 'path:Ch1/Heater2' 2>/dev/null
ACU_MODE=apply bash "$HERE/features/pvd-heater-temp-b4-offset.sh" "$FEAT2" >/dev/null 2>&1
rc_is '单加热器分支 rc=0' "$?" '0'
grep_has '单加热器 alias 无 Heater1 前缀' 'alias="/IO/Ch1Exports/HeaterTempB4OffsetAI"' \
    "$FEAT2/Control/Control_Ch1"
grep_has '单加热器内温监控' 'PedInnerTempAI' "$FEAT2/Control/Control_Ch1"
grep_not '单加热器不建 Heater2 数据点' 'Heater2TempB4OffsetAI' "$FEAT2/Control/Control_Ch1"
grep_has 'setPedTempVp 指向单加热器 alias' \
    'setPedTempVp type="method">/IO/Ch1Exports/HeaterTempB4OffsetAI' "$FEAT2/Control/Control_Ch1"

# 函数方式：source 只定义函数，调用时才执行，且不污染调用方变量
source "$HERE/features/pvd-heater-temp-b4-offset.sh"
FEAT3=$TMP/feat3
cp -r "$CFG" "$FEAT3"
SAVED_CFG=$ACU_CONFIG
SAVED_MODE=${ACU_MODE:-}
pvd_heater_temp_b4_offset "$FEAT3" apply >/dev/null 2>&1
rc_is 'source 后函数可执行 rc=0' "$?" '0'
grep_has '函数方式已改配置' 'Heater1TempB4OffsetAI' "$FEAT3/Control/Control_Ch1"
eq '函数不改变调用方 ACU_CONFIG' "$ACU_CONFIG" "$SAVED_CFG"
eq '函数不改变调用方 ACU_MODE' "${ACU_MODE:-}" "$SAVED_MODE"
pvd_heater_temp_b4_offset "$FEAT3" apply >/dev/null 2>&1
rc_is '函数二次执行 rc=1' "$?" '1'
(
    unset ACU_CONFIG
    source "$HERE/features/pvd-heater-temp-b4-offset.sh"
    [ -z "${ACU_CONFIG:-}" ]
)
rc_is '只 source 不设置 ACU_CONFIG' "$?" '0'
(
    source "$HERE/features/pvd-heater-temp-b4-offset"
    declare -F pvd_heater_temp_b4_offset >/dev/null
)
rc_is '无扩展名入口可 source' "$?" '0'

echo '== 12.1 嵌套布局：PhyHeater 在 FuncHeater 下'
# 腔室根 → <Heater class="FuncHeater"> → Heater1/Heater2。
# path: 段是"绝对深度 + 逐层直接子级"，脚本必须用 path:<CH>/@FuncHeater/<HEATER> 才能命中。
build_nested_config() {
    local dir=$1
    mkdir -p "$dir/Control"
    cat >"$dir/Control/Control_config.xml" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE Control[
<!ENTITY Ctrl_Ch1 SYSTEM "./Control_Ch1">
]>
<Control>
    &Ctrl_Ch1;
</Control>
EOF
    cat >"$dir/Control/Control_Ch1" <<'EOF'
<Ch1 class="PVD" type="instance" alias="/Control/Ch1Exports/Ch1">
    <Heater class="FuncHeater" type="instance" alias="/Control/Ch1Exports/Heater">
        <addPhyHeater type="method">Heater1,Heater1</addPhyHeater>
        <addPhyHeater type="method">Heater2,Heater2</addPhyHeater>
        <Heater1 class="PhyHeater" type="instance" alias="/Control/Ch1Exports/Heater1">
            <setTemp type="method">300</setTemp>
        </Heater1>
        <Heater2 class="PhyHeater" type="instance" alias="/Control/Ch1Exports/Heater2">
            <setTemp type="method">300</setTemp>
        </Heater2>
    </Heater>
    <setPedTempVp type="method">/IO/Ch1/Heater/Temperature1AI</setPedTempVp>
</Ch1>
EOF
}

FEAT4=$TMP/feat4
build_nested_config "$FEAT4"
ACU_MODE=apply bash "$HERE/features/pvd-heater-temp-b4-offset.sh" "$FEAT4" >/dev/null 2>&1
rc_is '嵌套双加热器分支 rc=0' "$?" '0'
grep_has '嵌套 Heater1 数据点位' 'Heater1TempB4OffsetAI' "$FEAT4/Control/Control_Ch1"
grep_has '嵌套 Heater1 外温监控' 'PedOuterTempAI' "$FEAT4/Control/Control_Ch1"
grep_has '嵌套 Heater2 内温监控' 'PedInnerTempAI' "$FEAT4/Control/Control_Ch1"
grep_has '嵌套 setPedTempVp 指向 Heater1 alias' \
    'setPedTempVp type="method">/IO/Ch1Exports/Heater1TempB4OffsetAI' "$FEAT4/Control/Control_Ch1"
cp "$FEAT4/Control/Control_Ch1" "$TMP/feat4.ctl"
ACU_MODE=apply bash "$HERE/features/pvd-heater-temp-b4-offset.sh" "$FEAT4" >/dev/null 2>&1
rc_is '嵌套双加热器二次执行 rc=1' "$?" '1'
same '嵌套双加热器二次执行零字节改动' "$FEAT4/Control/Control_Ch1" "$TMP/feat4.ctl"

FEAT5=$TMP/feat5
build_nested_config "$FEAT5"
ACU_CONFIG=$FEAT5 ACU_MODE=apply acu del-node "$FEAT5/Control/Control_Ch1" \
    'path:Ch1/@FuncHeater/Heater2' 2>/dev/null
ACU_MODE=apply bash "$HERE/features/pvd-heater-temp-b4-offset.sh" "$FEAT5" >/dev/null 2>&1
rc_is '嵌套单加热器分支 rc=0' "$?" '0'
grep_has '嵌套单加热器 alias 无 Heater1 前缀' 'alias="/IO/Ch1Exports/HeaterTempB4OffsetAI"' \
    "$FEAT5/Control/Control_Ch1"
grep_has '嵌套单加热器内温监控' 'PedInnerTempAI' "$FEAT5/Control/Control_Ch1"
grep_not '嵌套单加热器不建 Heater2 数据点' 'Heater2TempB4OffsetAI' "$FEAT5/Control/Control_Ch1"
grep_has '嵌套 setPedTempVp 指向单加热器 alias' \
    'setPedTempVp type="method">/IO/Ch1Exports/HeaterTempB4OffsetAI' "$FEAT5/Control/Control_Ch1"

echo '== 12.2 feature 移植：pressure-too-high-too-hot.sh'
build_pthth_config() {
    local dir=$1
    mkdir -p "$dir/Control"
    cat >"$dir/Control/Control_config.xml" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE Control[
<!ENTITY Ctrl_Ch1 SYSTEM "./Control_Ch1">
<!ENTITY Ctrl_ChC SYSTEM "./Control_ChC">
<!ENTITY Ctrl_ChB SYSTEM "./Control_ChB">
<!ENTITY Ctrl_Buffer SYSTEM "./Control_Buffer">
<!ENTITY Intlk_Ch1 SYSTEM "./Interlock_Ch1">
<!ENTITY Intlk_ChC SYSTEM "./Interlock_ChC">
<!ENTITY Intlk_ChB SYSTEM "./Interlock_ChB">
<!ENTITY Intlk_Buffer SYSTEM "./Interlock_Buffer">
<!ENTITY SimulatedFlag_Ch1 SYSTEM "../SimulatedFlag_Ch1">
<!ENTITY SimulatedFlag_ChC SYSTEM "../SimulatedFlag_ChC">
<!ENTITY SimulatedFlag_Platform SYSTEM "../SimulatedFlag_Platform">
]>
<Control>
    &Ctrl_Ch1;
    &Ctrl_ChC;
    &Ctrl_ChB;
    &Ctrl_Buffer;
    &Intlk_Ch1;
    &Intlk_ChC;
    &Intlk_ChB;
    &Intlk_Buffer;
</Control>
EOF
    cat >"$dir/Control/Control_Ch1" <<'EOF'
<Ch1 class="PVD" type="instance" alias="">
    <Heater1 class="PhyHeater" type="instance" alias=""/>
</Ch1>
EOF
    cat >"$dir/Control/Control_ChC" <<'EOF'
<ChC class="Degas" type="instance" alias="">
    <Heater1 class="PhyHeater" type="instance" alias=""/>
</ChC>
EOF
    cat >"$dir/Control/Control_ChB" <<'EOF'
<ChB class="LoadLock" type="instance" alias=""/>
EOF
    cat >"$dir/Control/Control_Buffer" <<'EOF'
<Buffer class="TransferChamber" type="instance" alias="">
    <Heater1 class="PhyHeater" type="instance" alias=""/>
</Buffer>
EOF
    cat >"$dir/Control/Interlock_Ch1" <<'EOF'
<Ch1>
    <VInterlocks>
        <DevicenetPLC class="VInterlock" type="instance" alias="">
            <setTrigger type="method">x</setTrigger>
        </DevicenetPLC>
    </VInterlocks>
</Ch1>
EOF
    cat >"$dir/Control/Interlock_ChC" <<'EOF'
<ChC>
    <VInterlocks>
        <Chamber class="VInterlock" type="instance" alias=""/>
    </VInterlocks>
</ChC>
EOF
    cat >"$dir/Control/Interlock_ChB" <<'EOF'
<ChB>
    <VInterlocks/>
</ChB>
EOF
    cat >"$dir/Control/Interlock_Buffer" <<'EOF'
<Buffer>
    <VInterlocks>
        <Chamber class="VInterlock" type="instance" alias=""/>
    </VInterlocks>
</Buffer>
EOF
}

PTH=$TMP/pth
build_pthth_config "$PTH"
cp "$PTH/Control/Interlock_Ch1" "$TMP/pth.il1"
cp "$PTH/Control/Interlock_ChC" "$TMP/pth.ilc"
cp "$PTH/Control/Interlock_Buffer" "$TMP/pth.ilb"
ACU_MODE=plan bash "$HERE/features/pressure-too-high-too-hot.sh" "$PTH" >"$TMP/pth.plan" 2>&1
rc_is 'PTHTH plan rc=0' "$?" '0'
same 'PTHTH plan 不改盘（Ch1）' "$PTH/Control/Interlock_Ch1" "$TMP/pth.il1"
same 'PTHTH plan 不改盘（ChC）' "$PTH/Control/Interlock_ChC" "$TMP/pth.ilc"
same 'PTHTH plan 不改盘（Buffer）' "$PTH/Control/Interlock_Buffer" "$TMP/pth.ilb"
grep_has 'PTHTH plan 显示新节点' 'PressureTooHighTooHot' "$TMP/pth.plan"
grep_has 'PTHTH plan 显示触发判据' 'IG_PressureAI' "$TMP/pth.plan"
grep_has 'PTHTH plan 显示实体' '&SimulatedFlag_Ch1;' "$TMP/pth.plan"

ACU_MODE=apply bash "$HERE/features/pressure-too-high-too-hot.sh" "$PTH" >/dev/null 2>&1
rc_is 'PTHTH apply rc=0' "$?" '0'
grep_has 'PTHTH 只在 Ch1/ChC/Buffer 建节点' '<PressureTooHighTooHot class="VInterlock" type="instance" alias="">' \
    "$PTH/Control/Interlock_Ch1"
grep_has 'PTHTH Ch1 压力判据' '/IO/Ch1Exports/IG_PressureAI &gt; 10.0' "$PTH/Control/Interlock_Ch1"
grep_has 'PTHTH Ch1 温度判据' '/IO/Ch1/Plc/PedTemperatureAI &gt; 100.0' "$PTH/Control/Interlock_Ch1"
grep_has 'PTHTH ChC 压力判据' '/IO/ChCExports/IG_PressureAI &gt; 10.0' "$PTH/Control/Interlock_ChC"
grep_has 'PTHTH Buffer 压力判据' '/IO/BufferExports/IG_PressureAI &gt; 10.0' "$PTH/Control/Interlock_Buffer"
grep_has 'PTHTH 判据转义 &' '&amp;&amp;' "$PTH/Control/Interlock_Ch1"
grep_has 'PTHTH Ch1 SimulatedFlag' '&SimulatedFlag_Ch1;' "$PTH/Control/Interlock_Ch1"
grep_has 'PTHTH ChC SimulatedFlag' '&SimulatedFlag_ChC;' "$PTH/Control/Interlock_ChC"
grep_has 'PTHTH Buffer 回退 Platform' '&SimulatedFlag_Platform;' "$PTH/Control/Interlock_Buffer"
grep_not 'PTHTH 不给无 PhyHeater 的腔室加' 'PressureTooHighTooHot' "$PTH/Control/Interlock_ChB"
cp "$PTH/Control/Interlock_Ch1" "$TMP/pth.il1.after"
ACU_MODE=apply bash "$HERE/features/pressure-too-high-too-hot.sh" "$PTH" >/dev/null 2>&1
rc_is 'PTHTH 二次执行 rc=1' "$?" '1'
same 'PTHTH 二次执行零字节改动' "$PTH/Control/Interlock_Ch1" "$TMP/pth.il1.after"

# 已有节点但 setTrigger 与目标不同：保留现场值，不覆盖也不报错。
PTH2=$TMP/pth2
build_pthth_config "$PTH2"
ACU_MODE=apply bash "$HERE/features/pressure-too-high-too-hot.sh" "$PTH2" >/dev/null 2>&1
ACU_MODE=apply acu set-method "$PTH2/Control/Interlock_Ch1" \
    'path:Ch1/VInterlocks/PressureTooHighTooHot' setTrigger '' 'custom-trigger' >/dev/null 2>&1
cp "$PTH2/Control/Interlock_Ch1" "$TMP/pth2.il1"
ACU_MODE=apply bash "$HERE/features/pressure-too-high-too-hot.sh" "$PTH2" >/dev/null 2>&1
rc_is 'PTHTH 已有不同 setTrigger 时 rc=1' "$?" '1'
grep_has 'PTHTH 保留现场 setTrigger' 'custom-trigger' "$PTH2/Control/Interlock_Ch1"
same 'PTHTH 已有不同 setTrigger 时零字节改动' "$PTH2/Control/Interlock_Ch1" "$TMP/pth2.il1"

# 函数方式：source 只定义函数，调用时才执行。
source "$HERE/features/pressure-too-high-too-hot.sh"
PTH3=$TMP/pth3
build_pthth_config "$PTH3"
pressure_too_high_too_hot "$PTH3" apply >/dev/null 2>&1
rc_is 'PTHTH source 后函数可执行 rc=0' "$?" '0'
grep_has 'PTHTH 函数方式已改配置' 'PressureTooHighTooHot' "$PTH3/Control/Interlock_Ch1"
(
    source "$HERE/features/pressure-too-high-too-hot"
    declare -F pressure_too_high_too_hot >/dev/null
)
rc_is 'PTHTH 无扩展名入口可 source' "$?" '0'

echo '== 12.3 feature 移植：pvd-heater-temp-b4-offset-v2.sh（互锁）'
# MX30 结构：Ch1 = HotAl（FuncHeater 下 PhyHeater/PhyHeater2/PhyHeater3），
# ChC / ChD = Degas（腔室根下单个 PhyHeater）。
build_v2_config() {
    local dir=$1 c
    mkdir -p "$dir/Control"
    cat >"$dir/Control/Control_config.xml" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE Control[
<!ENTITY Ctrl_Ch1 SYSTEM "./Control_Ch1">
<!ENTITY Ctrl_ChC SYSTEM "./Control_ChC">
<!ENTITY Ctrl_ChD SYSTEM "./Control_ChD">
<!ENTITY Intlk_Ch1 SYSTEM "./Interlock_Ch1">
<!ENTITY Intlk_ChC SYSTEM "./Interlock_ChC">
<!ENTITY Intlk_ChD SYSTEM "./Interlock_ChD">
]>
<Control>
    &Ctrl_Ch1;
    &Ctrl_ChC;
    &Ctrl_ChD;
    &Intlk_Ch1;
    &Intlk_ChC;
    &Intlk_ChD;
</Control>
EOF
    cat >"$dir/Control/Control_Ch1" <<'EOF'
<Ch1 class="PVD" type="instance" alias="">
    &SimulatedFlag_Ch1;
    <FuncHeater class="FuncHeater" type="instance" alias="">
        <PhyHeater class="PhyHeater" type="instance" alias=""/>
        <PhyHeater2 class="PhyHeater" type="instance" alias=""/>
        <PhyHeater3 class="PhyHeater" type="instance" alias=""/>
    </FuncHeater>
</Ch1>
EOF
    cat >"$dir/Control/Control_ChC" <<'EOF'
<ChC class="Degas" type="instance" alias="">
    &SimulatedFlag_ChC;
    <PhyHeater class="PhyHeater" type="instance" alias=""/>
</ChC>
EOF
    cat >"$dir/Control/Control_ChD" <<'EOF'
<ChD class="Degas" type="instance" alias="">
    &SimulatedFlag_ChD;
    <PhyHeater class="PhyHeater" type="instance" alias=""/>
</ChD>
EOF
    for c in Ch1 ChC ChD; do
        cat >"$dir/Control/Interlock_$c" <<EOF
<$c>
    <VInterlocks>
        <Existing class="VInterlock" type="instance" alias=""/>
    </VInterlocks>
    <SInterlocks/>
</$c>
EOF
    done
}

V2=$TMP/v2
build_v2_config "$V2"
cp -r "$V2" "$TMP/v2.orig"
ACU_MODE=plan bash "$HERE/features/pvd-heater-temp-b4-offset-v2.sh" "$V2" >"$TMP/v2.plan" 2>&1
rc_is 'v2 plan rc=0' "$?" '0'
diff -r "$V2" "$TMP/v2.orig" >/dev/null && ok 'v2 plan 不改盘' || bad 'v2 plan 改了盘'
grep_has 'v2 plan 显示新互锁节点' 'PressureTooHighTooHot' "$TMP/v2.plan"
grep_has 'v2 plan 显示 Degas 判据' 'IG_PressureAI > 550.0' "$TMP/v2.plan"
grep_has 'v2 plan 显示 HotAl 实体' '&SimulatedFlag_Ch1;' "$TMP/v2.plan"

ACU_MODE=apply bash "$HERE/features/pvd-heater-temp-b4-offset-v2.sh" "$V2" >"$TMP/v2.apply" 2>&1
rc_is 'v2 apply rc=0' "$?" '0'
grep_has 'v2 先改 Control' 'Heater1TempB4OffsetVp' "$V2/Control/Control_Ch1"
grep_has 'v2 HotAl 互锁节点属性' \
    '<PressureTooHighTooHot class="VInterlock" type="instance" alias="">' "$V2/Control/Interlock_Ch1"
grep_has 'v2 HotAl 压力判据' '/IO/Ch1Exports/IG_PressureAI &gt; 10.0' "$V2/Control/Interlock_Ch1"
grep_has 'v2 HotAl 温度判据' '/IO/Ch1Exports/Plc_ESCOuterTempAI &gt; 100.0' "$V2/Control/Interlock_Ch1"
grep_has 'v2 HotAl 判据转义 &' '&amp;&amp;' "$V2/Control/Interlock_Ch1"
grep_has 'v2 HotAl SimulatedFlag' '&SimulatedFlag_Ch1;' "$V2/Control/Interlock_Ch1"
grep_has 'v2 HotAl 关快抽阀' '/IO/Ch1Exports/Solenoid_V41DO,Close' "$V2/Control/Interlock_Ch1"
grep_has 'v2 HotAl 三路 ClosedLoop 复位' '/IO/Ch1/Heater/ClosedLoop3AO,10.0' "$V2/Control/Interlock_Ch1"
grep_has 'v2 Degas 互锁节点属性' \
    '<PressureTooHighTooHot class="VInterlock" type="instance">' "$V2/Control/Interlock_ChC"
grep_has 'v2 Degas 压力判据' '/IO/ChCExports/IG_PressureAI &gt; 550.0' "$V2/Control/Interlock_ChC"
grep_has 'v2 Degas 温度判据' '/IO/Platform/Plc/ChC/HeaterTcAI &gt; 100.0' "$V2/Control/Interlock_ChC"
grep_has 'v2 Degas 报警名' 'ChamberPressureOver10Torr,ERROR,ChC chamber' "$V2/Control/Interlock_ChC"
grep_has 'v2 Degas 关 Lamp' '/IO/LoadRack/Plc/ChC/LampInnerOnoffDO,Off' "$V2/Control/Interlock_ChC"
grep_has 'v2 Degas 关加热器' '/IO/Platform/Plc/ChC/HeaterEnDO,Off' "$V2/Control/Interlock_ChC"
grep_has 'v2 Degas 加热器复位' '/IO/Platform/Heater_ChC/ClosedLoopAO,10.0' "$V2/Control/Interlock_ChC"
grep_has 'v2 每腔文案用本腔名(ChD)' 'ChD chamber Heater is reset 10.' "$V2/Control/Interlock_ChD"
grep_not 'v2 文案不残留 Ch3' 'Ch3 chamber' "$V2/Control/Interlock_ChC"

cp -r "$V2" "$TMP/v2.after1"
ACU_MODE=apply bash "$HERE/features/pvd-heater-temp-b4-offset-v2.sh" "$V2" >/dev/null 2>&1
rc_is 'v2 二次执行 rc=1' "$?" '1'
diff -r "$V2" "$TMP/v2.after1" >/dev/null && ok 'v2 二次执行零字节改动' || bad 'v2 二次执行有改动'

# 互锁已存在且 setTrigger 是现场自定义值：保留原值，只补缺失的方法/动作。
V2B=$TMP/v2b
build_v2_config "$V2B"
cat >"$V2B/Control/Interlock_ChC" <<'EOF'
<ChC>
    <VInterlocks>
        <PressureTooHighTooHot class="VInterlock" type="instance">
            <setTrigger type="method">custom-trigger</setTrigger>
        </PressureTooHighTooHot>
    </VInterlocks>
    <SInterlocks/>
</ChC>
EOF
ACU_MODE=apply bash "$HERE/features/pvd-heater-temp-b4-offset-v2.sh" "$V2B" >/dev/null 2>&1
rc_is 'v2 已有自定义 setTrigger 时 rc=0' "$?" '0'
grep_has 'v2 保留现场 setTrigger' 'custom-trigger' "$V2B/Control/Interlock_ChC"
eq 'v2 不重复追加 setTrigger' \
    "$(acu methods "$V2B/Control/Interlock_ChC" 'path:ChC/VInterlocks/PressureTooHighTooHot' |
        awk -F'\t' '$1 == "setTrigger"' | wc -l | tr -d ' ')" '1'
grep_has 'v2 仍补齐缺失的报警' '<setIntlkAlarm' "$V2B/Control/Interlock_ChC"
grep_has 'v2 仍补齐缺失的动作' '<acceptUnknown' "$V2B/Control/Interlock_ChC"
cp "$V2B/Control/Interlock_ChC" "$TMP/v2b.il"
ACU_MODE=apply bash "$HERE/features/pvd-heater-temp-b4-offset-v2.sh" "$V2B" >/dev/null 2>&1
rc_is 'v2 自定义 setTrigger 二次执行 rc=1' "$?" '1'
same 'v2 自定义 setTrigger 二次执行零字节改动' "$V2B/Control/Interlock_ChC" "$TMP/v2b.il"

echo '== 12.4 feature 移植：v2 的 SInterlock（OpenV41/V42、OpenFastVentVlv 等）'
V2S=$TMP/v2s
build_v2_config "$V2S"
cp -r "$V2S" "$TMP/v2s.orig"
ACU_MODE=plan bash "$HERE/features/pvd-heater-temp-b4-offset-v2.sh" "$V2S" >"$TMP/v2s.plan" 2>&1
rc_is 'v2s plan rc=0' "$?" '0'
diff -r "$V2S" "$TMP/v2s.orig" >/dev/null && ok 'v2s plan 不改盘' || bad 'v2s plan 改了盘'
grep_has 'v2s plan 显示 OpenV41' 'OpenV41' "$TMP/v2s.plan"
grep_has 'v2s plan 显示 OpenFastVentVlv' 'OpenFastVentVlv' "$TMP/v2s.plan"

ACU_MODE=apply bash "$HERE/features/pvd-heater-temp-b4-offset-v2.sh" "$V2S" >/dev/null 2>&1
rc_is 'v2s apply rc=0' "$?" '0'
# Degas：<SInterlocks> 下三个 SInterlock。
grep_has 'v2s Degas OpenFastVentVlv 节点' \
    '<OpenFastVentVlv class="SInterlock" type="instance">' "$V2S/Control/Interlock_ChC"
grep_has 'v2s Degas OpenFastVentVlv 判据' 'Solenoid_ChC/FastVentVlvDO == Open' "$V2S/Control/Interlock_ChC"
grep_has 'v2s Degas checker 报警' \
    'createCheckerAlarm type="method">HighTempHeater,ERROR,ChC Heater' "$V2S/Control/Interlock_ChC"
grep_has 'v2s Degas checker 条件转义' 'HeaterTcAI &lt; 100.0' "$V2S/Control/Interlock_ChC"
grep_has 'v2s Degas OpenSlowVentVlv' \
    '<OpenSlowVentVlv class="SInterlock" type="instance">' "$V2S/Control/Interlock_ChC"
grep_has 'v2s Degas HeaterOn 判据' 'Heater_ChC/ClosedLoopAO &gt; 0.0' "$V2S/Control/Interlock_ChC"
grep_has 'v2s Degas HeaterOn checker' 'ChamberOver65' "$V2S/Control/Interlock_ChC"
grep_has 'v2s ChD 用本腔名' 'Solenoid_ChD/FastVentVlvDO == Open' "$V2S/Control/Interlock_ChD"
# HotAl：<SInterlocks> 下三个 SInterlock。
grep_has 'v2s HotAl OpenV41 节点' \
    '<OpenV41 class="SInterlock" type="instance" alias="">' "$V2S/Control/Interlock_Ch1"
grep_has 'v2s HotAl OpenV41 判据' '/IO/Ch1/Plc/Solenoid/V41DO == Open' "$V2S/Control/Interlock_Ch1"
grep_has 'v2s HotAl OpenV42 节点' \
    '<OpenV42 class="SInterlock" type="instance" alias="">' "$V2S/Control/Interlock_Ch1"
grep_has 'v2s HotAl HeaterOn 判据' '/IO/Ch1/Plc/HeaterOnoffDO == On' "$V2S/Control/Interlock_Ch1"
grep_has 'v2s HotAl FATAL checker' 'BakeoutNotPowerOff,FATAL' "$V2S/Control/Interlock_Ch1"
grep_has 'v2s HotAl HeaterOn checker' 'ChamberOver149' "$V2S/Control/Interlock_Ch1"

cp -r "$V2S" "$TMP/v2s.once"
ACU_MODE=apply bash "$HERE/features/pvd-heater-temp-b4-offset-v2.sh" "$V2S" >/dev/null 2>&1
rc_is 'v2s 二次执行 rc=1' "$?" '1'
diff -r "$V2S" "$TMP/v2s.once" >/dev/null && ok 'v2s 二次执行零字节改动' || bad 'v2s 二次执行有改动'

# 已有 OpenV41：自定义 setTrigger 和同名不同内容的 checker 应保留现场值、不重复。
V2M=$TMP/v2m
build_v2_config "$V2M"
V2M_IL=$V2M/Control/Interlock_Ch1
cat >"$V2M_IL" <<'EOF'
<Ch1>
    <VInterlocks/>
    <SInterlocks>
        <OpenV41 class="SInterlock" type="instance" alias="">
            <setTrigger type="method">custom-trigger</setTrigger>
            <createCheckerAlarm type="method">HighTempHeater,ERROR,custom-alarm</createCheckerAlarm>
            <addChecker type="method">(custom-check),HighTempHeater</addChecker>
        </OpenV41>
    </SInterlocks>
</Ch1>
EOF
ACU_MODE=apply bash "$HERE/features/pvd-heater-temp-b4-offset-v2.sh" "$V2M" >/dev/null 2>&1
rc_is 'v2m 已有 SInterlock rc=0' "$?" '0'
acu methods "$V2M_IL" 'path:Ch1/SInterlocks/OpenV41' >"$TMP/v2m.methods"
eq 'v2m 不重复 setTrigger' \
    "$(awk -F'\t' '$1 == "setTrigger"' "$TMP/v2m.methods" | wc -l | tr -d ' ')" '1'
grep_has 'v2m 保留现场 setTrigger' 'custom-trigger' "$TMP/v2m.methods"
eq 'v2m 不重复 createCheckerAlarm(HighTempHeater)' \
    "$(awk -F'\t' '$1 == "createCheckerAlarm" { split($2, a, ","); if (a[1] == "HighTempHeater") print }' \
        "$TMP/v2m.methods" | wc -l | tr -d ' ')" '1'
grep_has 'v2m 保留现场报警文案' 'custom-alarm' "$TMP/v2m.methods"
eq 'v2m 不重复 addChecker(HighTempHeater)' \
    "$(awk -F'\t' '$1 == "addChecker" { n = split($2, a, ","); if (a[n] == "HighTempHeater") print }' \
        "$TMP/v2m.methods" | wc -l | tr -d ' ')" '1'
grep_has 'v2m 保留现场 checker 条件' '(custom-check),HighTempHeater' "$TMP/v2m.methods"
grep_not 'v2m 不追加新的 HighTempHeater 条件' 'ProcessValue1AI' "$TMP/v2m.methods"
grep_has 'v2m 仍补齐缺失 checker' 'V2NotClosed' "$V2M_IL"
cp "$V2M_IL" "$TMP/v2m.il"
ACU_MODE=apply bash "$HERE/features/pvd-heater-temp-b4-offset-v2.sh" "$V2M" >/dev/null 2>&1
rc_is 'v2m 二次执行 rc=1' "$?" '1'
same 'v2m 二次执行零字节改动' "$V2M_IL" "$TMP/v2m.il"

echo '== 13. CRLF 保真'
CRLF=$TMP/crlf
build_config "$CRLF"
for x in "$CRLF"/Control/*; do sed -i 's/$/\r/' "$x"; done
ACU_CONFIG=$CRLF ACU_MODE=apply acu add-method "$CRLF/Control/Control_Ch1" \
    'path:Ch1/VInterlocks/ChamberAtTemp' crlfMethod v1
rc_is 'CRLF 配置 add-method rc=0' "$?" '0'
ACU_CONFIG=$CRLF ACU_MODE=apply acu add-data "$CRLF/Control/Control_Ch1" \
    'path:Ch1/Heater1' CrlfData 'dataType="D"' 'Bd=' 'Accuracy=0.01'
rc_is 'CRLF 配置 add-data rc=0' "$?" '0'
ACU_CONFIG=$CRLF ACU_MODE=apply acu add-entity "$CRLF/Control/Control_Ch1" \
    'path:Ch1/VInterlocks/ChamberAtTemp' SimulatedFlag_Ch1
rc_is 'CRLF 配置 add-entity rc=0' "$?" '0'
eq 'CRLF 文件没有混入 LF 行' "$(awk '$0 !~ /\r$/' "$CRLF/Control/Control_Ch1" | wc -l | tr -d ' ')" '0'
grep_has '新行以 CRLF 结尾' $'<crlfMethod type="method">v1</crlfMethod>\r' "$CRLF/Control/Control_Ch1"
grep_has '数据点位子元素以 CRLF 结尾' $'<Bd></Bd>\r' "$CRLF/Control/Control_Ch1"
grep_has '实体行以 CRLF 结尾' $'&SimulatedFlag_Ch1;\r' "$CRLF/Control/Control_Ch1"
ACU_CONFIG=$CRLF ACU_MODE=apply acu set-method "$CRLF/Control/Control_Ch1" \
    'path:Ch1/VInterlocks/ChamberAtTemp' crlfMethod v1 v2 >/dev/null 2>&1
rc_is 'CRLF 配置 set-method rc=0' "$?" '0'
eq 'CRLF 改写不产生双 CR' "$(grep -c $'\r\r' "$CRLF/Control/Control_Ch1")" '0'

echo '== 14. 解析自检'
ACU_CONFIG=$CFG acu check-config >/dev/null 2>&1
rc_is 'check-config 通过' "$?" '0'
printf '<Foo\n' >"$TMP/bad.xml"
acu check "$TMP/bad.xml" >/dev/null 2>&1
[ "$?" -ne 0 ] && ok 'check 能发现坏文件' || bad 'check 应报错'

echo '== 15. CDATA：整段跳过（配置里用 wrap 当注释）'
CD=$TMP/cdata
mkdir -p "$CD/Control"
cat >"$CD/Control/Control_config.xml" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE Control[
<!ENTITY Ctrl_Ch1 SYSTEM "./Control_Ch1">
<!ENTITY Ctrl_ChA SYSTEM "./Control_ChA">
<!ENTITY Intlk_Ch1 SYSTEM "./Interlock_Ch1">
]>
<Control>
    &Ctrl_Ch1;
    <![CDATA[
    &Ctrl_ChA;
    ]]>
    &Intlk_Ch1;
</Control>
EOF
cat >"$CD/Control/Control_Ch1" <<'EOF'
<Ch1 class="PVD" type="instance" alias="">
    <m type="method">a &gt; b</m>
    <Inline><![CDATA[ x]>y ]]></Inline>
    <Wrapped>
        <![CDATA[
        <Fake class="PhyHeater" type="instance" alias="">
            <sub type="method">v</sub>
        </Fake>
        ]]>
    </Wrapped>
    <PhyHeater class="PhyHeater" type="instance" alias=""/>
</Ch1>
EOF
cat >"$CD/Control/Control_ChA" <<'EOF'
<ChA class="LoadLock" type="instance" alias=""/>
EOF
cat >"$CD/Control/Interlock_Ch1" <<'EOF'
<Ch1>
    <VInterlocks/>
</Ch1>
EOF

ACU_CONFIG=$CD acu check "$CD/Control/Control_Ch1" >/dev/null 2>&1
rc_is 'CDATA 片段 check 通过' "$?" '0'
eq 'CDATA 里的实体引用不计入腔室' "$(ACU_CONFIG=$CD acu chambers | tr '\n' ' ')" 'Ch1 '
eq 'CDATA 里的节点不参与 class 统计' "$(ACU_CONFIG=$CD acu ch-count Ch1 PhyHeater)" '1'
ACU_CONFIG=$CD acu nodes "$CD/Control/Control_Ch1" >"$TMP/cdata.nodes"
grep_not 'CDATA 里的节点不出现在元素表' 'Fake' "$TMP/cdata.nodes"
grep_not 'CDATA 里的节点(子元素)不出现在元素表' 'sub' "$TMP/cdata.nodes"
grep_has 'CDATA 外的节点照常解析' $'^4\t10\t1\t    \tWrapped\t\t\t0\t' "$TMP/cdata.nodes"

ACU_CONFIG=$CD ACU_MODE=apply acu add-node "$CD/Control/Control_Ch1" \
    'path:Ch1/Wrapped' NewNode NewClass 'type="instance"' >/dev/null 2>&1
rc_is 'CDATA 之后 add-node rc=0' "$?" '0'
ACU_CONFIG=$CD ACU_MODE=apply acu add-method "$CD/Control/Control_Ch1" \
    'path:Ch1/Wrapped/NewNode' m1 v1 >/dev/null 2>&1
rc_is 'CDATA 之后 add-method rc=0' "$?" '0'
grep_has 'CDATA 标记原文保留' '<!\[CDATA\[' "$CD/Control/Control_Ch1"
grep_has 'CDATA 内容逐字保留' '        <Fake class="PhyHeater" type="instance" alias="">' "$CD/Control/Control_Ch1"
grep_has 'CDATA 之后的新节点已写入' '<NewNode class="NewClass" type="instance">' "$CD/Control/Control_Ch1"

printf '<Ch1>\n    <![CDATA[\n    <Fake/>\n</Ch1>\n' >"$CD/Control/Bad.xml"
ACU_CONFIG=$CD acu check "$CD/Control/Bad.xml" >/dev/null 2>&1
[ "$?" -ne 0 ] && ok '未闭合 CDATA 能被 check 发现' || bad 'check 应报未闭合 CDATA'
cp "$CD/Control/Bad.xml" "$TMP/bad.cdata.orig"
ACU_CONFIG=$CD ACU_MODE=apply acu add-node "$CD/Control/Bad.xml" '/' X X >/dev/null 2>&1
rc_is '未闭合 CDATA 时编辑 rc=2' "$?" '2'
same '未闭合 CDATA 时拒绝写盘' "$TMP/bad.cdata.orig" "$CD/Control/Bad.xml"

echo
printf '通过 %d 项，失败 %d 项\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
