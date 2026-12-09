#!/usr/bin/env bash
# acu.sh —— 只用 bash/awk/grep/sed 的设备 XML 配置补丁函数库
# VERSION = 0.3.0
#
# 用法：
#   source shell/acu.sh
#   ACU_CONFIG=config          # 配置根目录，默认 config
#   ACU_MODE=plan              # plan 或 apply
#
# 查询：
#   acu chambers                          腔室根标签列表
#   acu ch-list                           腔室表：TAG CLASS CONTROL_FILE INTERLOCK_FILE
#   acu ch-by-class CLASS                 按腔室根 class 定位，如 PVD → Ch1 Ch2 Ch5 Ch6
#   acu ch-by-subclass CLASS [N]          含 class 子节点的腔室；N 缺省=至少 1 个，给定=恰好 N 个
#   acu ch-count CH CLASS                 某腔室里 class 子节点的个数
#   acu ch-class CH                       腔室根 class
#   acu ch-file CH control|interlock      腔室对应片段文件路径
#   acu nodes FILE [SELECTOR]             列出元素：起止行 深度 缩进 标签 class type 自闭合 文本
#   acu methods FILE [SELECTOR]           列出方法：名字 值 行号
#   acu has-method FILE [SELECTOR] NAME [VALUE]   存在→0 并打印，否则→1
#
# 编辑（stdout=修改后内容；stderr= '+'/'-'/'!' 日志；退出码 0=有改动 1=无改动 2=出错）：
#   acu add-method FILE SELECTOR NAME [VALUE]     追加方法（幂等）
#   acu del-method FILE SELECTOR NAME [VALUE]     删除方法（幂等）；VALUE 省略=只删无值方法，* = 同名全删
#   acu set-method FILE SELECTOR NAME OLD NEW     改方法值（OLD 传空串=不限旧值）
#   acu set-class  FILE SELECTOR CLASS            增/改 class 属性（幂等）
#   acu del-class  FILE SELECTOR                  删除 class 属性（幂等）
#   acu add-node   FILE SELECTOR TAG CLASS [ATTRS...]   新增自闭合节点（幂等，按 tag）
#   acu add-data   FILE SELECTOR NAME [ATTRS] [TAG=VALUE...]
#                                                      新增数据点位（type="data" + 子元素，幂等，按 tag）
#   acu add-io     FILE SELECTOR NAME [ATTRS] [TAG=VALUE...] [&ENTITY;...]
#                                                      新增 IO 点位（不注入 type="data"；Bd=auto 推断板号；
#                                                      尾随 &ENTITY; 渲染成点位内最后一个子节点；幂等，按 tag）
#   acu add-entity FILE SELECTOR ENTITY           追加 &ENTITY; 实体引用（幂等，按实体名）
#   acu del-node   FILE SELECTOR                  删除节点（含子树）
#   acu add-setup  FILE [SELECTOR] PARAM [VALUE] [key=value...] [before=NAME|after=NAME]
#                                                      成对追加 <Param>/<Value>（幂等，按 param 名判重）
#   acu remove-setup FILE [SELECTOR] PARAM            成对删除 <Param>/<Value>（幂等）
#
# 校验：
#   acu check-setup FILE                        Setup 的 Param/Value 按下标一一同名（0=通过 1=有问题 2=出错）
#   acu check-setup-config                      批量校验 $ACU_CONFIG/Setup/*.xml
#
# SELECTOR 写法：
#   "" / "." / "/"        文件根元素
#   TAG                   任意深度的同名标签
#   @CLASS                任意深度、class 等于 CLASS 的元素
#   tag:TAG / class:CLASS / type:TYPE
#   path:A/B/@C           从根开始的结构路径（tag 或 @class 段，逐层直接子节点）
#
# 注意：只支持 pretty-print 配置（一个元素占一行、开标签不跨行）；未命中的字节逐字保留。

ACU_SH_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P) || return 1
ACU_AWK=$ACU_SH_DIR/acu.awk
ACU_CONFIG=${ACU_CONFIG:-config}
ACU_MODE=${ACU_MODE:-plan}

_ACU_INDEX_KEY=
_ACU_INDEX_DATA=
_ACU_INDEX_READY=

_acu_init_vars() {
    _ACU_SEL= _ACU_NAME= _ACU_VALUE= _ACU_OLD=
    _ACU_CLASS= _ACU_TAG= _ACU_ATTRS= _ACU_CHILDREN= _ACU_ENTITY= _ACU_COMMENT=
    _ACU_SETUP_ATTRS= _ACU_BEFORE= _ACU_AFTER=
}

_acu_usage() {
    cat <<'EOF'
用法: acu <命令> [参数...]

查询:
  chambers                              腔室根标签
  ch-list                               腔室表: TAG CLASS CONTROL_FILE INTERLOCK_FILE
  ch-by-class <CLASS>                   按腔室根 class 定位
  ch-by-subclass <CLASS> [N]            含 class 子节点的腔室（N=恰好 N 个）
  ch-count <CH> <CLASS>                 腔室里 class 子节点个数
  ch-class <CH>                         腔室根 class
  ch-file <CH> <control|interlock>      腔室片段文件
  nodes <FILE> [SELECTOR]               列出元素
  methods <FILE> [SELECTOR]             列出方法
  has-method <FILE> [SELECTOR] <NAME> [VALUE]

编辑（默认 plan，ACU_MODE=apply 才落盘）:
  add-method <FILE> <SELECTOR> <NAME> [VALUE]
  del-method <FILE> <SELECTOR> <NAME> [VALUE]
  set-method <FILE> <SELECTOR> <NAME> <OLD> <NEW>
  set-class  <FILE> <SELECTOR> <CLASS>
  del-class  <FILE> <SELECTOR>
  add-node   <FILE> <SELECTOR> <TAG> <CLASS> [ATTRS...]
  add-data   <FILE> <SELECTOR> <NAME> [ATTRS] [TAG=VALUE...]
  add-io     <FILE> <SELECTOR> <NAME> [ATTRS] [TAG=VALUE...] [&ENTITY;...]
  add-entity <FILE> <SELECTOR> <ENTITY>   追加 &ENTITY; 实体引用
  del-node   <FILE> <SELECTOR>
  add-setup  <FILE> [SELECTOR] <PARAM> [VALUE] [key=value...] [before=NAME|after=NAME]
  remove-setup <FILE> [SELECTOR] <PARAM>

校验:
  check-setup <FILE>                     Setup 的 Param/Value 按下标一致（0=通过 1=有问题 2=出错）
  check-setup-config                     批量校验 $ACU_CONFIG/Setup/*.xml

环境变量: ACU_CONFIG(默认 config) ACU_MODE(plan|apply) ACU_DIFF=1(plan 时打印 diff)
EOF
}

# ---------------- 内部：索引/腔室 ----------------

# 输出 master 声明里所有 Ctrl_/Intlk_ 片段的顶层元素：
#   kind \t entity \t tag \t class \t file
_acu_index() {
    if [ "$_ACU_INDEX_READY" = 1 ] && [ "$_ACU_INDEX_KEY" = "$ACU_CONFIG" ]; then
        printf '%s\n' "$_ACU_INDEX_DATA"
        return 0
    fi
    local data
    data=$(ACU_OP=index ACU_CONFIG="$ACU_CONFIG" awk -f "$ACU_AWK") || return $?
    _ACU_INDEX_READY=1
    _ACU_INDEX_KEY=$ACU_CONFIG
    _ACU_INDEX_DATA=$data
    printf '%s\n' "$data"
}

_acu_ch_list() {
    _acu_index | awk -F'\t' '
        $1 == "control"   { ctag[$3] = $3; cclass[$3] = $4; cfile[$3] = $5; cent[$3] = $2; order[++n] = $3; next }
        $1 == "interlock" { itag[$3] = $5; isuf[$2] = $5; next }
        END {
            for (i = 1; i <= n; i++) {
                t = order[i]
                il = itag[t]
                if (il == "") {
                    s = cent[t]
                    sub(/^Ctrl_/, "", s)
                    il = isuf["Intlk_" s]
                }
                printf "%s\t%s\t%s\t%s\n", t, cclass[t], cfile[t], il
            }
        }'
}

_acu_ch_by_class() {
    local class=$1
    [ -n "$class" ] || { echo '! 缺 class' >&2; return 2; }
    _acu_ch_list | awk -F'\t' -v c="$class" '$2 == c { print $1 }' | awk '!seen[$0]++'
}

_acu_ch_by_subclass() {
    local class=$1 want=${2:-} tag ctl cl il cnt
    [ -n "$class" ] || { echo '! 缺 class' >&2; return 2; }
    _acu_ch_list | while IFS=$'\t' read -r tag cls ctl il; do
        [ -n "$ctl" ] || continue
        cnt=$(ACU_OP=count-class ACU_FILE="$ctl" ACU_CLASS="$class" ACU_TAG="$tag" awk -f "$ACU_AWK") || continue
        if [ -n "$want" ]; then
            [ "$cnt" -eq "$want" ] 2>/dev/null && printf '%s\n' "$tag"
        else
            [ "$cnt" -gt 0 ] 2>/dev/null && printf '%s\n' "$tag"
        fi
    done | awk '!seen[$0]++'
}

_acu_ch_count() {
    local ch=$1 class=$2 file
    [ -n "$ch" ] && [ -n "$class" ] || { echo '! 用法: ch-count <CH> <CLASS>' >&2; return 2; }
    file=$(_acu_ch_file "$ch" control) || return $?
    ACU_OP=count-class ACU_FILE="$file" ACU_CLASS="$class" ACU_TAG="$ch" awk -f "$ACU_AWK"
}

_acu_ch_class() {
    local ch=$1
    [ -n "$ch" ] || { echo '! 缺腔室名' >&2; return 2; }
    _acu_ch_list | awk -F'\t' -v t="$ch" '$1 == t { print $2; exit }'
}

_acu_ch_file() {
    local ch=$1 kind=${2:-control} row file
    [ -n "$ch" ] || { echo '! 缺腔室名' >&2; return 2; }
    row=$(_acu_ch_list | awk -F'\t' -v t="$ch" '$1 == t { print; exit }')
    [ -n "$row" ] || { echo "! 找不到腔室 $ch" >&2; return 2; }
    case $kind in
        control)   file=$(printf '%s\n' "$row" | cut -f3) ;;
        interlock) file=$(printf '%s\n' "$row" | cut -f4) ;;
        *) echo "! 未知片段类型 $kind（control|interlock）" >&2; return 2 ;;
    esac
    [ -n "$file" ] || { echo "! 腔室 $ch 没有 $kind 片段" >&2; return 2; }
    printf '%s\n' "$file"
}

# 查询类薄封装
_acu_nodes() {
    local file=$1 sel=${2:-}
    [ -n "$file" ] && [ -f "$file" ] || { echo "! 文件不存在: $file" >&2; return 2; }
    ACU_OP=nodes ACU_FILE="$file" ACU_SEL="$sel" awk -f "$ACU_AWK"
}

_acu_methods() {
    local file=$1 sel=${2:-}
    [ -n "$file" ] && [ -f "$file" ] || { echo "! 文件不存在: $file" >&2; return 2; }
    ACU_OP=methods ACU_FILE="$file" ACU_SEL="$sel" awk -f "$ACU_AWK"
}

_acu_check() {
    local file=$1
    [ -n "$file" ] && [ -f "$file" ] || { echo "! 文件不存在: $file" >&2; return 2; }
    ACU_OP=check ACU_FILE="$file" awk -f "$ACU_AWK"
}

_acu_check_config() {
    local file n=0 bad=0
    while IFS= read -r file; do
        [ -n "$file" ] || continue
        n=$((n + 1))
        if ! ACU_OP=check ACU_FILE="$file" awk -f "$ACU_AWK" 2>/dev/null; then
            echo "!! 解析告警: $file" >&2
            ACU_OP=check ACU_FILE="$file" awk -f "$ACU_AWK" >/dev/null
            bad=$((bad + 1))
        fi
    done < <(_acu_ch_list | awk -F'\t' '{print $3; print $4}' | awk 'NF && !seen[$0]++')
    printf '共检查 %d 个片段文件，%d 个有告警\n' "$n" "$bad"
    [ "$bad" -eq 0 ]
}

_acu_has_method() {
    local file=$1 sel=${2:-} name=$3 value=${4:-}
    [ -n "$file" ] && [ -f "$file" ] || { echo "! 文件不存在: $file" >&2; return 2; }
    [ -n "$name" ] || { echo '! 缺方法名' >&2; return 2; }
    ACU_OP=has-method ACU_FILE="$file" ACU_SEL="$sel" ACU_NAME="$name" ACU_VALUE="$value" \
        awk -f "$ACU_AWK"
}

# ---------------- 内部：编辑 ----------------

_acu_edit() {
    local op=$1 file=$2 tmp rc noeol=0 lastbyte
    [ -n "$file" ] && [ -f "$file" ] || { echo "! 文件不存在: $file" >&2; return 2; }
    # 原文件末行没有换行符时，写回也要保持不带换行（gawk getline 读不出这条信息，先在这里探测）。
    lastbyte=$(tail -c 1 -- "$file" 2>/dev/null)
    [ -n "$lastbyte" ] && noeol=1
    tmp=$(mktemp "${file}.acu.XXXXXX") || return 2
    ACU_OP="$op" ACU_FILE="$file" \
    ACU_SEL="$_ACU_SEL" ACU_NAME="$_ACU_NAME" ACU_VALUE="$_ACU_VALUE" \
    ACU_OLD="$_ACU_OLD" ACU_CLASS="$_ACU_CLASS" ACU_TAG="$_ACU_TAG" \
    ACU_ATTRS="$_ACU_ATTRS" ACU_CHILDREN="$_ACU_CHILDREN" ACU_ENTITY="$_ACU_ENTITY" \
    ACU_COMMENT="$_ACU_COMMENT" \
    ACU_SETUP_ATTRS="$_ACU_SETUP_ATTRS" ACU_BEFORE="$_ACU_BEFORE" ACU_AFTER="$_ACU_AFTER" \
    ACU_NOEOL="$noeol" \
        awk -f "$ACU_AWK" > "$tmp"
    rc=$?
    case $rc in
        0)
            if [ "$ACU_MODE" = apply ]; then
                chmod --reference="$file" "$tmp" 2>/dev/null ||
                    chmod "$(stat -c %a "$file" 2>/dev/null || echo 644)" "$tmp" 2>/dev/null
                mv -f "$tmp" "$file"
            else
                [ -n "${ACU_DIFF:-}" ] && diff -u "$file" "$tmp"
                rm -f "$tmp"
            fi
            ;;
        *)
            rm -f "$tmp"
            ;;
    esac
    return $rc
}

# ---------------- 公开 API ----------------

acu_add_method() {
    local file=$1 sel=${2:-} name=$3 value=${4:-}
    [ -n "$file" ] && [ -n "$sel" ] || true
    [ -n "$file" ] && [ -n "$name" ] || { echo '! 用法: add-method FILE SELECTOR NAME [VALUE]' >&2; return 2; }
    _acu_init_vars
    _ACU_SEL=$sel _ACU_NAME=$name _ACU_VALUE=$value
    [ -n "${ACU_METHOD_COMMENT:-}" ] && _ACU_COMMENT=$ACU_METHOD_COMMENT
    _acu_edit add-method "$file"
}

acu_del_method() {
    local file=$1 sel=${2:-} name=$3 value=${4:-}
    [ -n "$file" ] && [ -n "$name" ] || { echo '! 用法: del-method FILE SELECTOR NAME [VALUE]' >&2; return 2; }
    _acu_init_vars
    _ACU_SEL=$sel _ACU_NAME=$name _ACU_VALUE=$value
    _acu_edit del-method "$file"
}

acu_set_method() {
    local file=$1 sel=${2:-} name=$3 old=$4 new=$5
    [ -n "$file" ] && [ -n "$name" ] || { echo '! 用法: set-method FILE SELECTOR NAME OLD NEW' >&2; return 2; }
    _acu_init_vars
    _ACU_SEL=$sel _ACU_NAME=$name _ACU_OLD=$old _ACU_VALUE=$new
    _acu_edit set-method "$file"
}

acu_set_class() {
    local file=$1 sel=${2:-} class=$3
    [ -n "$file" ] && [ -n "$class" ] || { echo '! 用法: set-class FILE SELECTOR CLASS' >&2; return 2; }
    _acu_init_vars
    _ACU_SEL=$sel _ACU_CLASS=$class
    _acu_edit set-class "$file"
}

acu_del_class() {
    local file=$1 sel=${2:-}
    [ -n "$file" ] || { echo '! 用法: del-class FILE SELECTOR' >&2; return 2; }
    _acu_init_vars
    _ACU_SEL=$sel
    _acu_edit del-class "$file"
}

acu_del_node() {
    local file=$1 sel=${2:-}
    [ -n "$file" ] || { echo '! 用法: del-node FILE SELECTOR' >&2; return 2; }
    _acu_init_vars
    _ACU_SEL=$sel
    _acu_edit del-node "$file"
}

acu_add_node() {
    local file=$1 sel=${2:-} tag=$3 class=$4 attrs=${5:-}
    [ -n "$file" ] && [ -n "$tag" ] && [ -n "$class" ] ||
        { echo '! 用法: add-node FILE SELECTOR TAG CLASS [ATTRS...]' >&2; return 2; }
    _acu_init_vars
    _ACU_SEL=$sel _ACU_TAG=$tag _ACU_CLASS=$class _ACU_ATTRS=$attrs
    _acu_edit add-node "$file"
}

# 新增数据点位：<NAME type="data" ATTRS...> + 子元素 + </NAME>。
# 额外参数每个是 TAG=VALUE（无 "=" 视为空值）；空值渲染成对空标签 <TAG></TAG>。
acu_add_data() {
    local file=$1 sel=${2:-} name=${3:-} attrs=${4:-}
    [ -n "$file" ] && [ -n "$name" ] ||
        { echo '! 用法: add-data FILE SELECTOR NAME [ATTRS] [TAG=VALUE...]' >&2; return 2; }
    _acu_init_vars
    _ACU_SEL=$sel _ACU_NAME=$name _ACU_ATTRS=$attrs
    if [ $# -gt 4 ]; then
        shift 4
        _ACU_CHILDREN=$(printf '%s\n' "$@")
    fi
    _acu_edit add-data "$file"
}

# 新增 IO 点位：<NAME ATTRS...> + 子元素 + (&ENTITY;)* + </NAME>（幂等，按 tag 判重）。
# 与 add-data 的差别：不注入 type="data"；Bd=auto 沿用同处已有点位板号、否则按腔室号 ChN→N*100；
# 尾随 &ENTITY;（&NAME; 或 &NAME 都可）渲染成点位内最后一个子节点。
# 点位名 / 子元素标签 / 实体名只接受 XML Name 字符；ATTRS 须形如 name="value"（值内不能有裸 < > 或换行）；
# 任一不合法或编辑过程出错即返回 2 且不写盘（不会把部分结果当成成功）。
acu_add_io() {
    local file=$1 sel=${2:-} name=${3:-} attrs=${4:-}
    [ -n "$file" ] && [ -n "$name" ] ||
        { echo '! 用法: add-io FILE SELECTOR NAME [ATTRS] [TAG=VALUE...] [&ENTITY;...]' >&2; return 2; }
    _acu_init_vars
    _ACU_SEL=$sel _ACU_NAME=$name _ACU_ATTRS=$attrs
    if [ $# -gt 4 ]; then
        shift 4
        _ACU_CHILDREN=$(printf '%s\n' "$@")
    fi
    _acu_edit add-io "$file"
}

# 在选区末尾追加 &ENTITY; 实体引用（如 SimulatedFlag_Ch1）。
# ENTITY 可写成 "SimulatedFlag_Ch1" 或 "&SimulatedFlag_Ch1;"；幂等键是实体名。
acu_add_entity() {
    local file=$1 sel=${2:-} entity=${3:-}
    [ -n "$file" ] && [ -n "$entity" ] ||
        { echo '! 用法: add-entity FILE SELECTOR ENTITY' >&2; return 2; }
    entity=${entity#&}
    entity=${entity%;}
    case $entity in
        ''|*[!A-Za-z0-9_.:-]*)
            echo "! 非法实体名: $entity（只接受 XML Name 字符）" >&2
            return 2
            ;;
    esac
    _acu_init_vars
    _ACU_SEL=$sel _ACU_ENTITY=$entity
    _acu_edit add-entity "$file"
}

# ---------------- Setup：Param/Value 成对原语与校验 ----------------

# 新增 Setup 参数对：anchor（缺省=文件根）下追加 <Param name=.../>，其首个 <Option> 里追加
# <Value paramName=...>VALUE</Value>。两侧各自按 name / paramName 判重，只补缺失的一侧（幂等）。
#   acu add-setup FILE [SELECTOR] PARAM [VALUE] [key=value...] [before=NAME|after=NAME]
# key=value 是 <Param> 的属性，书写顺序任意：规范键（dataObject/type/min/max/maxLength/
# descriptorList/units/accuracy/default）自动按设备 Setup 的规范顺序输出，其余按书写顺序追加；
# VALUE 省略或空串 → <Value paramName="X"></Value>；before/after 按基准参数名同步定位两侧
# （before 优先，基准找不到时退化为末尾并 ! 告警）；anchor 下有多个 <Option> 时整体拒绝。
acu_add_setup() {
    local file=$1 sel=${2:-} param=${3:-} value=${4:-}
    [ -n "$file" ] && [ -n "$param" ] ||
        { echo '! 用法: add-setup FILE [SELECTOR] PARAM [VALUE] [key=value...] [before=NAME|after=NAME]' >&2; return 2; }
    _acu_init_vars
    _ACU_SEL=$sel _ACU_NAME=$param _ACU_VALUE=$value
    if [ $# -gt 4 ]; then
        shift 4
        local -a rest=()
        local a
        for a in "$@"; do
            case $a in
                before=*) _ACU_BEFORE=${a#before=} ;;
                after=*)  _ACU_AFTER=${a#after=} ;;
                *)        rest+=("$a") ;;
            esac
        done
        if [ ${#rest[@]} -gt 0 ]; then
            _ACU_SETUP_ATTRS=$(printf '%s\n' "${rest[@]}")
        fi
    fi
    _acu_edit add-setup "$file"
}

# 删除 Setup 参数对：anchor 下所有 <Param name=X>，与其首个 <Option> 下所有 <Value paramName=X>。
# 两侧各自独立匹配（有几处删几处）；都不存在 → no-op（幂等）。
acu_remove_setup() {
    local file=$1 sel=${2:-} param=${3:-}
    [ -n "$file" ] && [ -n "$param" ] ||
        { echo '! 用法: remove-setup FILE [SELECTOR] PARAM' >&2; return 2; }
    _acu_init_vars
    _ACU_SEL=$sel _ACU_NAME=$param
    _acu_edit remove-setup "$file"
}

# Setup 一致性校验：<Param name> 与 <Option>/<Value paramName> 按下标一一同名。
# 退出码：0=通过 1=发现问题 2=出错（文件不存在 / 解析告警）。
_acu_check_setup() {
    local file=$1
    [ -n "$file" ] && [ -f "$file" ] || { echo "! 文件不存在: $file" >&2; return 2; }
    ACU_OP=check-setup ACU_FILE="$file" awk -f "$ACU_AWK"
}

# 批量校验 $ACU_CONFIG/Setup/*.xml（目录不存在=通过；口径同 Go setupcheck.CheckDir）。
_acu_check_setup_config() {
    local dir=$ACU_CONFIG/Setup f n=0 bad=0
    if [ ! -d "$dir" ]; then
        printf '未找到 %s，跳过 Setup 校验\n' "$dir"
        return 0
    fi
    for f in "$dir"/*.xml; do
        [ -f "$f" ] || continue
        case $f in *~) continue ;; esac
        n=$((n + 1))
        if ! ACU_OP=check-setup ACU_FILE="$f" awk -f "$ACU_AWK"; then
            bad=$((bad + 1))
        fi
    done
    printf '共检查 %d 个 Setup 文件，%d 个有问题\n' "$n" "$bad"
    [ "$bad" -eq 0 ]
}

# ---------------- 命令分发 ----------------

acu() {
    local cmd=${1:-}
    if [ $# -gt 0 ]; then shift; fi
    case $cmd in
        chambers)      _acu_ch_list | cut -f1 | awk '!seen[$0]++' ;;
        ch-list)       _acu_ch_list ;;
        ch-by-class)   _acu_ch_by_class "$@" ;;
        ch-by-subclass) _acu_ch_by_subclass "$@" ;;
        ch-count)      _acu_ch_count "$@" ;;
        ch-class)      _acu_ch_class "$@" ;;
        ch-file)       _acu_ch_file "$@" ;;
        nodes)         _acu_nodes "$@" ;;
        check)         _acu_check "$@" ;;
        check-config)  _acu_check_config ;;
        methods)       _acu_methods "$@" ;;
        has-method)    _acu_has_method "$@" ;;
        add-method)    acu_add_method "$@" ;;
        del-method)    acu_del_method "$@" ;;
        set-method)    acu_set_method "$@" ;;
        set-class)     acu_set_class "$@" ;;
        del-class)     acu_del_class "$@" ;;
        add-node)      acu_add_node "$@" ;;
        add-data)      acu_add_data "$@" ;;
        add-io)        acu_add_io "$@" ;;
        add-entity)    acu_add_entity "$@" ;;
        del-node)      acu_del_node "$@" ;;
        add-setup)     acu_add_setup "$@" ;;
        remove-setup)  acu_remove_setup "$@" ;;
        check-setup)   _acu_check_setup "$@" ;;
        check-setup-config) _acu_check_setup_config ;;
        ''|-h|--help|help) _acu_usage ;;
        *) echo "! 未知命令: $cmd" >&2; _acu_usage >&2; return 2 ;;
    esac
}
