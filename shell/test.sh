#!/usr/bin/env bash
# shell/acu.sh 通用能力自测：不依赖具体 features 文件或仓库 config/，全部夹具在 mktemp 临时目录里构造。
# 运行：bash shell/test.sh
set -u

HERE=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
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

echo '== 11. add-entity：实体引用'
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

echo '== 12. add-data：数据点位（type="data" + 子元素）'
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

echo '== 16. add-io：IO 点位（不注入 type="data"、Bd=auto、尾随 &实体;）'
IO=$TMP/io.xml
cat >"$IO" <<'EOF'
<Ch1>
    <IG>
        <OnOffDI dataType="I" accessMode="R" simulated="" alias="/IO/Ch1Exports/IG_OnOffDI">
            <Bd>410</Bd>
            <Ch>4101</Ch>
            <DescriptorList>OFF:0,ON:1</DescriptorList>
        </OnOffDI>
    </IG>
    <Gauge class="PhyGauge" type="instance" alias=""/>
</Ch1>
EOF
IO_ATTRS='dataType="I" accessMode="RW" simulated="" alias="/IO/Ch1Exports/IG_OnOffDO"'
ACU_MODE=apply acu add-io "$IO" 'path:Ch1/IG' OnOffDO "$IO_ATTRS" \
    'Bd=auto' 'Ch=4901' 'Min=0' 'Max=1' 'Unit=' 'Note=a & b > c' '&SimulatedFlag_Ch1;'
rc_is 'add-io rc=0' "$?" '0'
grep_not '不注入 type="data"' 'type="data"' "$IO"
grep_has '开标签按书写顺序带属性' \
    '<OnOffDO dataType="I" accessMode="RW" simulated="" alias="/IO/Ch1Exports/IG_OnOffDO">' "$IO"
eq 'Bd=auto 沿用同处已有点位板号' "$(grep -c '<Bd>410</Bd>' "$IO")" '2'
grep_has '点位缩进沿用同级子节点' '^        <OnOffDO ' "$IO"
grep_has '子元素缩进 +4' '^            <Bd>410</Bd>$' "$IO"
grep_has '空值子元素渲染成对标签' '^            <Unit></Unit>$' "$IO"
grep_has '子元素文本转义' '^            <Note>a &amp; b &gt; c</Note>$' "$IO"
grep_has '实体引用行缩进 +4' '^            &SimulatedFlag_Ch1;$' "$IO"
eq '实体引用是点位内最后一个子节点' \
    "$(awk '/^            &SimulatedFlag_Ch1;$/{getline; print; exit}' "$IO")" '        </OnOffDO>'
cp "$IO" "$TMP/io.after"
ACU_MODE=apply acu add-io "$IO" 'path:Ch1/IG' OnOffDO "$IO_ATTRS" \
    'Bd=auto' 'Ch=4901' 'Min=0' 'Max=1' 'Unit=' 'Note=a & b > c' '&SimulatedFlag_Ch1;' 2>/dev/null
rc_is '二次 add-io rc=1' "$?" '1'
same '二次 add-io 零字节改动' "$IO" "$TMP/io.after"
# 判重键只有 name：同名但属性/子元素不同也视为已存在（与 Go add-io 一致）
ACU_MODE=apply acu add-io "$IO" 'path:Ch1/IG' OnOffDO 'dataType="X"' 'Bd=1' 2>/dev/null
rc_is '同名不同属性仍判为已存在 rc=1' "$?" '1'
same '同名不同属性零字节改动' "$IO" "$TMP/io.after"

# 自闭合 anchor 局部展开 + Bd=auto 按腔室号推断 + 实体名可省略分号
ACU_MODE=apply acu add-io "$IO" 'path:Ch1/Gauge' GaugeAI 'dataType="D" accessMode="R"' \
    'Bd=auto' 'Ch=' '&SimulatedFlag_Ch1'
rc_is '自闭合 anchor add-io rc=0' "$?" '0'
grep_has '自闭合 anchor 已展开' '^    </Gauge>$' "$IO"
grep_has 'Bd=auto 按腔室号推断 Ch1→100' '^            <Bd>100</Bd>$' "$IO"
grep_has '空值子元素成对标签(自闭合 anchor)' '^            <Ch></Ch>$' "$IO"
grep_has '实体名可省略分号' '^            &SimulatedFlag_Ch1;$' "$IO"

# plan 不写盘
cp "$IO" "$TMP/io.plan"
cp "$IO" "$TMP/io.plan.bak"
ACU_MODE=plan acu add-io "$TMP/io.plan" 'path:Ch1/IG' PlanOnlyAI 'dataType="D"' 'Bd=auto' 'Ch=1' \
    >/dev/null 2>&1
rc_is 'plan 模式 rc=0（有改动）' "$?" '0'
same 'plan 模式不改文件' "$TMP/io.plan" "$TMP/io.plan.bak"

# 判重只看 anchor 的直接子节点；Bd=auto 也只看直接子节点
DEEP=$TMP/io.deep
cat >"$DEEP" <<'EOF'
<Ch1>
    <IG>
        <Sub>
            <DeepAI dataType="D">
                <Bd>1</Bd>
            </DeepAI>
        </Sub>
    </IG>
</Ch1>
EOF
ACU_MODE=apply acu add-io "$DEEP" 'path:Ch1/IG' DeepAI 'dataType="D"' 'Bd=auto' 'Ch=1'
rc_is '深层同名不算已存在 rc=0' "$?" '0'
eq '深层同名点位已新增到 anchor 下' "$(grep -c '<DeepAI dataType="D">' "$DEEP")" '2'
grep_has 'Bd=auto 只看直接子节点（推不出按腔室号）' '<Bd>100</Bd>' "$DEEP"

# 多个 anchor 各自沿用本处板号，互不复用
MULTI=$TMP/io.multi
cat >"$MULTI" <<'EOF'
<Ch2>
    <G1 class="Gauge">
        <P1>
            <Bd>410</Bd>
        </P1>
    </G1>
    <G2 class="Gauge">
        <P2>
            <Bd>420</Bd>
        </P2>
    </G2>
</Ch2>
EOF
ACU_MODE=apply acu add-io "$MULTI" '@Gauge' NewAI 'dataType="D"' 'Bd=auto' 'Ch=1'
rc_is '多 anchor add-io rc=0' "$?" '0'
eq '多 anchor 各自沿用本处板号(410)' "$(grep -c '<Bd>410</Bd>' "$MULTI")" '2'
eq '多 anchor 各自沿用本处板号(420)' "$(grep -c '<Bd>420</Bd>' "$MULTI")" '2'
cp "$MULTI" "$TMP/io.multi.after"
ACU_MODE=apply acu add-io "$MULTI" '@Gauge' NewAI 'dataType="D"' 'Bd=auto' 'Ch=1' 2>/dev/null
rc_is '多 anchor 二次 rc=1' "$?" '1'
same '多 anchor 二次零字节改动' "$MULTI" "$TMP/io.multi.after"

# 不支持的输入一律 rc=2 且不写盘
cp "$IO" "$TMP/io.err"
ACU_MODE=apply acu add-io "$TMP/io.err" 'path:Ch1/IG' 'Bad Name' 'dataType="D"' >/dev/null 2>&1
rc_is '非法点位名 rc=2' "$?" '2'
ACU_MODE=apply acu add-io "$TMP/io.err" 'path:Ch1/IG' OkAI 'dataType="D"' 'Bad Tag=1' >/dev/null 2>&1
rc_is '非法子元素标签 rc=2' "$?" '2'
ACU_MODE=apply acu add-io "$TMP/io.err" 'path:Ch1/IG' OkAI 'dataType="D"' '&bad name;' >/dev/null 2>&1
rc_is '非法实体名 rc=2' "$?" '2'
ACU_MODE=apply acu add-io "$TMP/io.err" 'path:Ch1/IG' OkAI 'alias="a>b"' >/dev/null 2>&1
rc_is '属性值含裸 > rc=2' "$?" '2'
ACU_MODE=apply acu add-io "$TMP/io.err" 'path:Ch1/IG' OkAI 'alias="a' >/dev/null 2>&1
rc_is '属性引号不配对 rc=2' "$?" '2'
ACU_MODE=apply acu add-io "$TMP/io.err" 'path:Ch1/IG' OkAI '&SimulatedFlag_Ch1;' >/dev/null 2>&1
rc_is '实体误放 ATTRS 位 rc=2' "$?" '2'
ACU_MODE=apply acu add-io "$TMP/io.err" 'path:Ch1/Nope' OkAI 'dataType="D"' >/dev/null 2>&1
rc_is 'anchor 无匹配 rc=2' "$?" '2'
same '出错用例一律不写盘' "$TMP/io.err" "$IO"

# 多个命中里有一个形态不支持 → 整体拒绝，不留部分结果
PART=$TMP/io.partial
cat >"$PART" <<'EOF'
<Ch3>
    <A/><X class="G"/>
    <Y class="G"/>
</Ch3>
EOF
cp "$PART" "$TMP/io.partial.bak"
ACU_MODE=apply acu add-io "$PART" '@G' NewAI 'dataType="D"' 'Bd=auto' 'Ch=1' >/dev/null 2>&1
rc_is '多命中中一个形态不支持 rc=2' "$?" '2'
same '部分出错时整体拒绝写盘' "$PART" "$TMP/io.partial.bak"

# CRLF 保真
IOCRLF=$TMP/io.crlf
printf '<Ch1>\r\n    <IG/>\r\n</Ch1>\r\n' >"$IOCRLF"
ACU_MODE=apply acu add-io "$IOCRLF" 'path:Ch1/IG' CrlfAI 'dataType="D"' 'Bd=auto' 'Ch=1' \
    '&SimulatedFlag_Ch1;'
rc_is 'CRLF 配置 add-io rc=0' "$?" '0'
eq 'CRLF 文件没有混入 LF 行' "$(awk '$0 !~ /\r$/' "$IOCRLF" | wc -l | tr -d ' ')" '0'
grep_has '新子元素行以 CRLF 结尾' $'<Bd>100</Bd>\r' "$IOCRLF"
grep_has '实体行以 CRLF 结尾' $'&SimulatedFlag_Ch1;\r' "$IOCRLF"

# 末行无换行的文件，写回后也不能凭空补换行
IONOEOL=$TMP/io.noeol
printf '<Ch1>\n    <IG/>\n</Ch1>' >"$IONOEOL"
ACU_MODE=apply acu add-io "$IONOEOL" 'path:Ch1/IG' NoEolAI 'dataType="D"' 'Bd=auto' 'Ch=1' \
    >/dev/null 2>&1
rc_is '末行无换行文件可编辑' "$?" '0'
[ -n "$(tail -c 1 -- "$IONOEOL")" ] && ok '末行仍无换行符' || bad '末行被补了换行符'
grep_has '末行无换行文件内容正确' '<NoEolAI dataType="D">' "$IONOEOL"

echo '== 17. add-data 回归（共用块渲染重构后行为不变）'
DATA=$TMP/io.data
cat >"$DATA" <<'EOF'
<Ch1>
    <IG>
        <P1>
            <Bd>410</Bd>
        </P1>
    </IG>
</Ch1>
EOF
ACU_MODE=apply acu add-data "$DATA" 'path:Ch1/IG' DemoB4AI 'dataType="D" accessMode="R"' \
    'Bd=auto' 'Ch=' 'Accuracy=0.01'
rc_is 'add-data rc=0' "$?" '0'
grep_has 'add-data 仍注入 type="data"' '<DemoB4AI type="data" dataType="D" accessMode="R">' "$DATA"
grep_has 'add-data 的 Bd=auto 保持字面量（未启用推断）' '<Bd>auto</Bd>' "$DATA"
grep_has 'add-data 空值子元素成对标签' '<Ch></Ch>' "$DATA"
grep_has 'add-data 有值子元素' '<Accuracy>0.01</Accuracy>' "$DATA"
cp "$DATA" "$TMP/io.data.after"
ACU_MODE=apply acu add-data "$DATA" 'path:Ch1/IG' DemoB4AI 'dataType="D" accessMode="R"' \
    'Bd=auto' 'Ch=' 'Accuracy=0.01' 2>/dev/null
rc_is '二次 add-data rc=1' "$?" '1'
same '二次 add-data 零字节改动' "$DATA" "$TMP/io.data.after"

echo
printf '通过 %d 项，失败 %d 项\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
