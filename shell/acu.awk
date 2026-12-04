# acu.awk —— 供 shell/acu.sh 调用的行式 XML 解析/编辑内核。
#
# 设计约定（与现场配置一致）：
#   * pretty-print：一个元素占一行；开标签不跨行；注释可跨行；实体引用 &X; 独占一行或行内。
#   * <![CDATA[ ... ]]> 段可跨行，整段跳过（配置里有用它包住内容当注释的写法，与 Go 的
#     xmldoc 口径一致）：段内节点不建树、不参与 class 统计，按 "]]>" 精确结束。
#   * 属性值不包含裸 '>'（现场配置成立；含 '>' 的表达式一律写成 &gt;）。
#   * 只做"目标区间"编辑：未命中的行逐字保留（含行尾换行、CRLF、缩进）。
#
# 输入全部经环境变量 ACU_* 传入（避免 awk -v 的转义解释）：
#   ACU_OP ACU_FILE ACU_SEL ACU_NAME ACU_VALUE ACU_OLD ACU_CLASS ACU_TAG ACU_ATTRS
#   ACU_CHILDREN ACU_ENTITY ACU_COMMENT ACU_CONFIG
# 输出：
#   查询类 op  -> stdout = 结果（TAB 分隔）
#   编辑类 op  -> stdout = 修改后的完整文件内容；stderr = '+'/'-'/'!' 日志
# 退出码：编辑类 0=有改动 1=无改动 2=出错；查询类始终 0（出错 2）。

function trim(s) {
    sub(/^[ \t\r]+/, "", s)
    sub(/[ \t\r]+$/, "", s)
    return s
}

function decode(s,  t) {
    t = s
    gsub(/&lt;/, "<", t)
    gsub(/&gt;/, ">", t)
    gsub(/&quot;/, "\"", t)
    gsub(/&apos;/, "'", t)
    gsub(/&amp;/, "\\&", t)
    return t
}

function encode(s,  t) {
    t = s
    gsub(/&/, "\\&amp;", t)
    gsub(/</, "\\&lt;", t)
    gsub(/>/, "\\&gt;", t)
    return t
}

function encode_attr(s,  t) {
    t = encode(s)
    gsub(/"/, "\\&quot;", t)
    return t
}

function isws(c) {
    return c == " " || c == "\t" || c == "\r"
}

# 从属性串里取某个属性的值；属性值支持单/双引号与裸值。
function getattr(attrs, key,  i, n, j, nm, q, val) {
    i = 1
    n = length(attrs)
    while (i <= n) {
        while (i <= n && isws(substr(attrs, i, 1))) i++
        if (i > n) return ""
        j = i
        while (j <= n && !isws(substr(attrs, j, 1)) && substr(attrs, j, 1) != "=") j++
        nm = substr(attrs, i, j - i)
        i = j
        while (i <= n && isws(substr(attrs, i, 1))) i++
        val = ""
        if (substr(attrs, i, 1) == "=") {
            i++
            while (i <= n && isws(substr(attrs, i, 1))) i++
            q = substr(attrs, i, 1)
            if (q == "\"" || q == "'") {
                i++
                j = index(substr(attrs, i), q)
                if (j == 0) {
                    val = substr(attrs, i)
                    i = n + 1
                } else {
                    val = substr(attrs, i, j - 1)
                    i = i + j
                }
            } else {
                j = i
                while (j <= n && !isws(substr(attrs, j, 1))) j++
                val = substr(attrs, i, j - i)
                i = j
            }
        }
        if (nm == key) return val
    }
    return ""
}

function outln(msg) {
    print msg > "/dev/stderr"
}

function parseerror(msg) {
    outln("! " msg)
    errcount++
}

function load(path,  line) {
    nlines = 0
    crlf = 0
    while ((getline line < path) > 0) {
        nlines++
        if (line ~ /\r$/) crlf = 1
        lines[nlines] = line
    }
    close(path)
    return nlines
}

# 扫描当前 lines[]，填充元素表：st/en=起止行，dep=深度(根=0)，ind=缩进，tg=标签，
# cl=class，ty=type，slf=自闭合，par=父元素 id，val=单行元素文本(已解码)。
function scan(  ln, line, n, i, c, s, k, tagtext, nm, attrs, selfc, rest, m, k2, cname, text, id, j, expected, found, inline, incdata) {
    split("", st); split("", en); split("", dep); split("", ind); split("", tg)
    split("", cl); split("", ty); split("", slf); split("", par); split("", val)
    split("", stackid); split("", stacktag)
    nrec = 0
    sp = 0
    incomment = 0
    incdata = 0
    for (ln = 1; ln <= nlines; ln++) {
        line = lines[ln]
        match(line, /^[ \t]*/)
        ind0 = substr(line, 1, RLENGTH)
        n = length(line)
        i = 1
        while (i <= n) {
            if (incomment) {
                s = substr(line, i)
                j = index(s, "-->")
                if (j == 0) { i = n + 1; break }
                i = i + j + 2
                incomment = 0
                continue
            }
            if (incdata) {
                s = substr(line, i)
                j = index(s, "]]>")
                if (j == 0) { i = n + 1; break }
                i = i + j + 2
                incdata = 0
                continue
            }
            c = substr(line, i, 1)
            if (c != "<") { i++; continue }
            if (substr(line, i, 4) == "<!--") {
                s = substr(line, i + 4)
                j = index(s, "-->")
                if (j == 0) { incomment = 1; i = n + 1; break }
                i = i + 4 + j + 2
                continue
            }
            if (substr(line, i, 9) == "<![CDATA[") {
                # CDATA 段整段跳过：配置里有用 <![CDATA[...]]> 包住内容当注释(wrap)的写法，
                # 与 Go xmldoc 口径一致。按 "]]>" 精确结束，避免内容里的 '>'、']>' 误截断。
                s = substr(line, i + 9)
                j = index(s, "]]>")
                if (j == 0) { incdata = 1; i = n + 1; break }
                i = i + 9 + j + 2
                continue
            }
            s = substr(line, i)
            k = index(s, ">")
            if (k == 0) {
                parseerror("第 " ln " 行开标签跨行或不完整，暂不支持")
                i = n + 1
                break
            }
            tagtext = substr(s, 2, k - 2)
            i = i + k
            if (substr(tagtext, 1, 1) == "/") {         # 闭标签
                nm = trim(substr(tagtext, 2))
                if (sp == 0) {
                    parseerror("第 " ln " 行多余的闭标签 </" nm ">")
                    continue
                }
                if (stacktag[sp] != nm) {
                    found = 0
                    for (j = sp; j >= 1; j--) {
                        if (stacktag[j] == nm) { found = j; break }
                    }
                    if (found == 0) {
                        parseerror("第 " ln " 行闭标签 </" nm "> 与栈顶 <" stacktag[sp] "> 不匹配")
                        sp = 0
                        continue
                    }
                    for (j = sp; j > found; j--) en[stackid[j]] = ln
                    sp = found
                }
                id = stackid[sp]
                en[id] = ln
                sp--
                continue
            }
            selfc = 0
            if (substr(tagtext, length(tagtext), 1) == "/") {
                selfc = 1
                tagtext = substr(tagtext, 1, length(tagtext) - 1)
            }
            nm = tagtext
            sub(/[ \t\r].*/, "", nm)
            attrs = substr(tagtext, length(nm) + 1)
            inline = 0
            text = ""
            if (!selfc) {
                rest = substr(line, i)
                m = index(rest, "<")
                if (m > 0 && substr(rest, m, 2) == "</") {
                    s = substr(rest, m)
                    k2 = index(s, ">")
                    cname = trim(substr(s, 3, k2 - 3))
                    if (cname == nm) {
                        inline = 1
                        text = substr(line, i, m - 1)
                        i = i + m + k2 - 1
                    }
                }
            }
            nrec++
            id = nrec
            st[id] = ln
            en[id] = (selfc || inline) ? ln : 0
            dep[id] = sp
            par[id] = (sp > 0) ? stackid[sp] : 0
            ind[id] = ind0
            tg[id] = nm
            cl[id] = getattr(attrs, "class")
            ty[id] = getattr(attrs, "type")
            slf[id] = selfc ? 1 : 0
            val[id] = (inline && text != "") ? decode(text) : ""
            if (!selfc && !inline) {
                sp++
                stackid[sp] = id
                stacktag[sp] = nm
            }
        }
    }
    if (incomment) parseerror("文件结束仍在注释块内")
    if (incdata) parseerror("文件结束仍在 CDATA 块内")
    if (sp > 0) {
        for (j = sp; j >= 1; j--) en[stackid[j]] = nlines
        parseerror("文件结束仍有 " sp " 个元素未闭合（已按末行收口）")
    }
}

function emit(s) {
    if (crlf) {
        sub(/\r$/, "", s)   # 行内容里已有的 \r 由这里统一补，避免出现双 CR
        print s "\r"
    } else print s
}

# 输出修改结果并返回退出码；未命中的行逐字输出。
# noeol=1 表示原文件末行没有换行符，此时末行也必须原样不带换行输出。
function finish(  ln, k, last) {
    for (ln = 1; ln <= nlines; ln++) {
        if (injectn[ln] > 0) {
            for (k = 1; k <= injectn[ln]; k++) emit(inject[ln, k])
        }
        if (deleted[ln]) continue
        last = (noeol && ln == nlines)
        if (replaced[ln] != "") {
            if (last) printf "%s", replaced[ln]
            else emit(replaced[ln])
            continue
        }
        if (last) printf "%s", lines[ln]
        else print lines[ln]
    }
    exit(changed ? 0 : 1)
}

function curline(ln) {
    if (replaced[ln] != "") return replaced[ln]
    return lines[ln]
}

# 判断元素是否独占一行（用于安全地整行删除/改写）
function element_only(ln, id,  t, nm) {
    t = trim(curline(ln))
    nm = tg[id]
    if (substr(t, 1, length(nm) + 1) != "<" nm) return 0
    if (slf[id]) return (t ~ /\/>$/)
    if (st[id] == en[id]) return (t ~ ("</" nm ">$"))
    return (t ~ />$/)
}

# ---------------- 选择器 ----------------
# "" / "." / "/"  -> 根元素
# "@CLASS"        -> class 等于 CLASS 的任意深度元素
# "class:CLASS" / "tag:TAG" / "type:TYPE" -> 同上
# "path:A/B/@C"   -> 从根开始的结构路径；tag 段匹配标签，@ 段匹配 class
function seg_match(id, seg,  nm) {
    if (substr(seg, 1, 1) == "@") return cl[id] == substr(seg, 2)
    if (seg == "*") return 1
    return tg[id] == seg
}

function select_sel(  nseg, segs, i, id, k, d, ok, anc) {
    split("", selmark)
    nsel = 0
    if (sel == "" || sel == "." || sel == "/") {
        for (id = 1; id <= nrec; id++) {
            if (dep[id] == 0) { selmark[id] = 1; nsel++ }
        }
        return nsel
    }
    if (substr(sel, 1, 1) == "@") {
        for (id = 1; id <= nrec; id++)
            if (cl[id] == substr(sel, 2)) { selmark[id] = 1; nsel++ }
        return nsel
    }
    if (substr(sel, 1, 6) == "class:") {
        for (id = 1; id <= nrec; id++)
            if (cl[id] == substr(sel, 7)) { selmark[id] = 1; nsel++ }
        return nsel
    }
    if (substr(sel, 1, 4) == "tag:") {
        for (id = 1; id <= nrec; id++)
            if (tg[id] == substr(sel, 5)) { selmark[id] = 1; nsel++ }
        return nsel
    }
    if (substr(sel, 1, 5) == "type:") {
        for (id = 1; id <= nrec; id++)
            if (ty[id] == substr(sel, 6)) { selmark[id] = 1; nsel++ }
        return nsel
    }
    if (substr(sel, 1, 5) == "path:") {
        nseg = split(substr(sel, 6), segs, "/")
        for (id = 1; id <= nrec; id++) {
            if (dep[id] != nseg - 1) continue
            # 收集祖先链 anc[0..dep]
            split("", anc)
            d = id
            anc[dep[id]] = d
            for (k = dep[id]; k > 0; k--) {
                d = par[d]
                anc[k - 1] = d
            }
            ok = 1
            for (k = 1; k <= nseg; k++) {
                if (!seg_match(anc[k - 1], segs[k])) { ok = 0; break }
            }
            if (ok) { selmark[id] = 1; nsel++ }
        }
        return nsel
    }
    # 裸标签名
    for (id = 1; id <= nrec; id++)
        if (tg[id] == sel) { selmark[id] = 1; nsel++ }
    return nsel
}

function first_child(id,  k) {
    for (k = id + 1; k <= nrec; k++) {
        if (dep[k] <= dep[id]) return 0
        if (par[k] == id) return k
    }
    return 0
}

# 缩进一步的长度（从文档里已有的父子缩进推断，缺省 4）
function step_indent(  id, c) {
    if (step_ok) return step_str
    for (id = 1; id <= nrec; id++) {
        c = first_child(id)
        if (c && length(ind[c]) > length(ind[id])) {
            step_str = substr(ind[c], length(ind[id]) + 1)
            step_ok = 1
            return step_str
        }
    }
    step_str = "    "
    step_ok = 1
    return step_str
}

function child_indent(id,  c) {
    c = first_child(id)
    if (c) return ind[c]
    return ind[id] step_indent()
}

function is_descendant_of_matched(id,  d) {
    d = par[id]
    while (d > 0) {
        if (selmark[d]) return 1
        d = par[d]
    }
    return 0
}

# ---------------- 查询 op ----------------

function op_docinfo(  id) {
    for (id = 1; id <= nrec; id++) {
        if (dep[id] == 0) printf "%s\t%s\n", tg[id], cl[id]
    }
    exit(0)
}

function root_of(id,  d) {
    d = id
    while (par[d] > 0) d = par[d]
    return d
}

# 统计 class 子节点个数；ACU_TAG 非空时只统计该顶层元素（腔室根）下的后代。
function op_count_class(  id, c, r) {
    c = 0
    for (id = 1; id <= nrec; id++) {
        if (dep[id] == 0 || cl[id] != cls) continue
        if (tag != "") {
            r = root_of(id)
            if (tg[r] != tag) continue
        }
        c++
    }
    print c
    exit(0)
}

function op_nodes(  id) {
    if (sel == "") {
        for (id = 1; id <= nrec; id++)
            printf "%d\t%d\t%d\t%s\t%s\t%s\t%s\t%d\t%s\n", st[id], en[id], dep[id], ind[id], tg[id], cl[id], ty[id], slf[id], val[id]
        exit(0)
    }
    select_sel()
    for (id = 1; id <= nrec; id++) {
        if (!selmark[id]) continue
        printf "%d\t%d\t%d\t%s\t%s\t%s\t%s\t%d\t%s\n", st[id], en[id], dep[id], ind[id], tg[id], cl[id], ty[id], slf[id], val[id]
    }
    exit(0)
}

function op_methods(  id, c) {
    if (sel == "") {
        # 不带 anchor：列出文件里任意深度的全部方法
        for (id = 1; id <= nrec; id++)
            if (ty[id] == "method") printf "%s\t%s\t%d\n", tg[id], val[id], st[id]
        exit(0)
    }
    select_sel()
    if (nsel == 0) { outln("! anchor 无匹配: " sel); exit(2) }
    for (id = 1; id <= nrec; id++) {
        if (!selmark[id]) continue
        for (c = id + 1; c <= nrec; c++) {
            if (dep[c] <= dep[id]) break
            if (par[c] != id) continue
            if (ty[c] != "method") continue
            printf "%s\t%s\t%d\n", tg[c], val[c], st[c]
        }
    }
    exit(0)
}

# 删除口径（与 Go 的 remove-method 对齐）：value 省略=只删无值方法；"*"=同名全删；否则名字+值全等。
function del_method_matches(id, nm, v) {
    if (ty[id] != "method" || tg[id] != nm) return 0
    if (v == "*") return 1
    if (v == "") return val[id] == ""
    return val[id] == v
}

function method_matches(id, nm, v) {
    if (ty[id] != "method") return 0
    if (tg[id] != nm) return 0
    if (v == "") return 1
    return val[id] == v
}

function op_has_method(  id, c, hit) {
    hit = 0
    if (sel == "") {
        for (id = 1; id <= nrec; id++) {
            if (!method_matches(id, name, value)) continue
            printf "%s\t%s\t%d\n", tg[id], val[id], st[id]
            hit = 1
        }
        exit(hit ? 0 : 1)
    }
    select_sel()
    for (id = 1; id <= nrec; id++) {
        if (!selmark[id]) continue
        for (c = id + 1; c <= nrec; c++) {
            if (dep[c] <= dep[id]) break
            if (par[c] != id) continue
            if (!method_matches(c, name, value)) continue
            printf "%s\t%s\t%d\n", tg[c], val[c], st[c]
            hit = 1
        }
    }
    exit(hit ? 0 : 1)
}

# ---------------- 编辑 op ----------------

function method_line(indent,  s) {
    s = indent "<" name " type=\"method\""
    if (comment != "") s = s " comment=\"" encode_attr(comment) "\""
    if (value == "") return s "/>"
    return s ">" encode(value) "</" name ">"
}

function op_add_method(  id, c, ln, newline, closeind, t, pos) {
    select_sel()
    if (nsel == 0) { outln("! anchor 无匹配: " sel); exit(2) }
    for (id = 1; id <= nrec; id++) {
        if (!selmark[id]) continue
        for (c = id + 1; c <= nrec; c++) {
            if (dep[c] <= dep[id]) break
            if (par[c] != id) continue
            if (method_matches(c, name, value)) break
        }
        if (c <= nrec && c > id && par[c] == id && method_matches(c, name, value)) {
            outln("- 方法 " name "(" value ") 已存在于 <" tg[id] ">")
            continue
        }
        if (slf[id] || st[id] == en[id]) {
            # 自闭合 / 同行成对标签：局部展开为三行，其余字节不动
            if (!element_only(st[id], id)) {
                parseerror("第 " st[id] " 行 <" tg[id] "> 与其它内容同行，暂不支持在其上加方法")
                continue
            }
            t = curline(st[id])
            if (slf[id]) sub(/\/>[ \t\r]*$/, ">", t)
            else sub(("</" tg[id] ">[ \t\r]*$"), "", t)
            closeind = ind[id]
            newline = method_line(closeind step_indent())
            deleted[st[id]] = 1
            inject[st[id], ++injectn[st[id]]] = t
            inject[st[id], ++injectn[st[id]]] = newline
            inject[st[id], ++injectn[st[id]]] = closeind "</" tg[id] ">"
        } else {
            ln = en[id]
            inject[ln, ++injectn[ln]] = method_line(child_indent(id))
        }
        changed = 1
        outln("+ 新增方法 " name "(" value ") → <" tg[id] ">")
    }
    finish()
}

function op_del_method(  id, c, ln, hit) {
    select_sel()
    if (nsel == 0) { outln("! anchor 无匹配: " sel); exit(2) }
    for (id = 1; id <= nrec; id++) {
        if (!selmark[id]) continue
        for (c = id + 1; c <= nrec; c++) {
            if (dep[c] <= dep[id]) break
            if (par[c] != id) continue
            if (!del_method_matches(c, name, value)) continue
            if (st[c] != en[c] || !element_only(st[c], c)) {
                parseerror("第 " st[c] " 行方法 " tg[c] " 跨行或与其它内容同行，暂不支持删除")
                continue
            }
            deleted[st[c]] = 1
            changed = 1
            outln("+ 删除方法 " tg[c] "(" val[c] ") → <" tg[id] ">")
        }
    }
    if (!changed) outln("- 未找到要删除的方法 " name "(" value ")")
    finish()
}

function op_set_method(  id, c, ln, t, p, q, enc, hit) {
    select_sel()
    if (nsel == 0) { outln("! anchor 无匹配: " sel); exit(2) }
    for (id = 1; id <= nrec; id++) {
        if (!selmark[id]) continue
        for (c = id + 1; c <= nrec; c++) {
            if (dep[c] <= dep[id]) break
            if (par[c] != id) continue
            if (ty[c] != "method" || tg[c] != name) continue
            if (oldv != "" && val[c] != oldv) continue
            if (val[c] == value && !slf[c]) {
                outln("- 方法 " name " 的值已是 " value)
                continue
            }
            if (st[c] != en[c] || !element_only(st[c], c)) {
                parseerror("第 " st[c] " 行方法 " tg[c] " 跨行或与其它内容同行，暂不支持改值")
                continue
            }
            ln = st[c]
            t = curline(ln)
            enc = encode(value)
            if (slf[c]) {
                # <m type="method"/> -> <m type="method">value</m>
                p = index(t, "/>")
                t = substr(t, 1, p - 1) ">" enc "</" name ">" substr(t, p + 2)
            } else {
                p = index(t, ">")
                q = index(t, "</" name ">")
                if (p == 0 || q == 0 || q <= p) {
                    parseerror("第 " ln " 行无法定位方法 " name " 的文本")
                    continue
                }
                t = substr(t, 1, p) enc substr(t, q)
            }
            replaced[ln] = t
            changed = 1
            outln("+ 修改方法 " name " 的值: " val[c] " → " value)
        }
    }
    if (!changed) outln("- 未找到可修改的方法 " name)
    finish()
}

function op_set_class(  id, ln, t, p, enc, oldattr) {
    select_sel()
    if (nsel == 0) { outln("! 选择器无匹配: " sel); exit(2) }
    enc = encode_attr(cls)
    for (id = 1; id <= nrec; id++) {
        if (!selmark[id]) continue
        if (cl[id] == cls) {
            outln("- <" tg[id] "> 的 class 已是 " cls)
            continue
        }
        ln = st[id]
        t = curline(ln)
        # 只允许改"本行第一个标签"就是目标元素，避免误改同行的兄弟/子元素
        if (substr(trim(t), 1, length(tg[id]) + 1) != "<" tg[id]) {
            parseerror("第 " ln " 行 <" tg[id] "> 不在行首，暂不支持改 class")
            continue
        }
        if (cl[id] != "") {
            oldattr = "class=\"" cl[id] "\""
            p = index(t, oldattr)
            if (p == 0) {
                parseerror("第 " ln " 行找不到 class=\"" cl[id] "\"")
                continue
            }
            t = substr(t, 1, p - 1) "class=\"" enc "\"" substr(t, p + length(oldattr))
        } else {
            p = index(t, ">")
            if (p == 0) { parseerror("第 " ln " 行找不到开标签结尾"); continue }
            # 自闭合 <X/>：插在斜杠前；<X > 之类少见形态也兼容
            if (substr(t, p - 1, 1) == "/") {
                t = substr(t, 1, p - 2) " class=\"" enc "\"/" substr(t, p)
            } else {
                t = substr(t, 1, p - 1) " class=\"" enc "\"" substr(t, p)
            }
        }
        replaced[ln] = t
        changed = 1
        outln("+ 设置 <" tg[id] "> class=" cls)
    }
    if (!changed) outln("- 无 class 变更")
    finish()
}

function op_del_class(  id, ln, t, p, q, start) {
    select_sel()
    if (nsel == 0) { outln("! 选择器无匹配: " sel); exit(2) }
    for (id = 1; id <= nrec; id++) {
        if (!selmark[id]) continue
        if (cl[id] == "") { outln("- <" tg[id] "> 没有 class 属性"); continue }
        ln = st[id]
        t = curline(ln)
        if (substr(trim(t), 1, length(tg[id]) + 1) != "<" tg[id]) {
            parseerror("第 " ln " 行 <" tg[id] "> 不在行首，暂不支持删 class")
            continue
        }
        p = index(t, "class=\"" cl[id] "\"")
        if (p == 0) { parseerror("第 " ln " 行找不到 class=\"" cl[id] "\""); continue }
        q = "class=\"" cl[id] "\""
        start = p
        while (start > 1 && isws(substr(t, start - 1, 1))) start--
        t = substr(t, 1, start - 1) substr(t, p + length(q))
        replaced[ln] = t
        changed = 1
        outln("+ 删除 <" tg[id] "> 的 class=" cl[id])
    }
    if (!changed) outln("- 无 class 变更")
    finish()
}

function op_del_node(  id, ln) {
    select_sel()
    if (nsel == 0) { outln("! 选择器无匹配: " sel); exit(2) }
    for (id = 1; id <= nrec; id++) {
        if (!selmark[id]) continue
        if (is_descendant_of_matched(id)) continue
        if (st[id] == en[id] && !element_only(st[id], id)) {
            parseerror("第 " st[id] " 行 <" tg[id] "> 与其它内容同行，暂不支持删除")
            continue
        }
        for (ln = st[id]; ln <= en[id]; ln++) deleted[ln] = 1
        changed = 1
        outln("+ 删除节点 <" tg[id] ">（第 " st[id] "-" en[id] " 行）")
    }
    if (!changed) outln("- 未找到要删除的节点")
    finish()
}

function op_add_node(  id, c, ln, t, rendered, closeind, extra) {
    select_sel()
    if (nsel == 0) { outln("! anchor 无匹配: " sel); exit(2) }
    extra = attrs
    if (extra != "") extra = " " extra
    rendered = "<" tag " class=\"" encode_attr(cls) "\"" extra "/>"
    for (id = 1; id <= nrec; id++) {
        if (!selmark[id]) continue
        for (c = id + 1; c <= nrec; c++) {
            if (dep[c] <= dep[id]) break
            if (par[c] != id) continue
            if (tg[c] == tag) break
        }
        if (c <= nrec && c > id && par[c] == id && tg[c] == tag) {
            outln("- 节点 <" tag "> 已存在于 <" tg[id] "> 下")
            continue
        }
        if (slf[id] || st[id] == en[id]) {
            if (!element_only(st[id], id)) {
                parseerror("第 " st[id] " 行 <" tg[id] "> 与其它内容同行，暂不支持新增子节点")
                continue
            }
            t = curline(st[id])
            if (slf[id]) sub(/\/>[ \t\r]*$/, ">", t)
            else sub(("</" tg[id] ">[ \t\r]*$"), "", t)
            closeind = ind[id]
            deleted[st[id]] = 1
            inject[st[id], ++injectn[st[id]]] = t
            inject[st[id], ++injectn[st[id]]] = ind[id] step_indent() rendered
            inject[st[id], ++injectn[st[id]]] = closeind "</" tg[id] ">"
        } else {
            ln = en[id]
            inject[ln, ++injectn[ln]] = child_indent(id) rendered
        }
        changed = 1
        outln("+ 新增节点 <" tag " class=" cls "> → <" tg[id] ">")
    }
    finish()
}

# 名字校验：标签名/实体名只接受 XML Name 字符（与 acu.sh add-entity 的实体名校验同口径）。
# 空白、< > / = 引号 & 等字符会破坏"一行一个元素"的排版或 XML 合法性，一律拒绝而不是悄悄写坏。
function bad_name(s) {
    return (s !~ /^[A-Za-z0-9_.:-]+$/)
}

# 属性串校验（仅 add-io）：必须是若干个 name="value" / name='value' 赋值，值内不能有裸 < > 与换行。
# 允许值内写实体引用（&gt; / &amp;），与现场配置写法一致；不合规即拒绝，
# 避免写出 scan() 读不回来的标签——那会让该文件后续所有编辑都被解析告警挡住。
function bad_attrs(s,  t) {
    if (s ~ /[\r\n]/) return 1
    t = s
    sub(/^[ \t]+/, "", t)
    sub(/[ \t]+$/, "", t)
    if (t == "") return 0
    return (t !~ /^([A-Za-z0-9_.:-]+=("[^"<>]*"|'[^'<>]*')([ \t]+[A-Za-z0-9_.:-]+=("[^"<>]*"|'[^'<>]*'))*)$/)
}

# 解析 ACU_CHILDREN（每行一个条目）：
#   TAG=VALUE / TAG  -> 子元素（无 "=" 视为空值，渲染成对空标签）
#   &NAME; / &NAME   -> 点位内末尾的实体引用（仅 strict=1 即 add-io 时识别）
# strict=0（add-data）保持既有行为不变；strict=1 时校验名字，非法即 parseerror，由调用方拒绝输出。
function parse_children(  n, i, arr, s, p, e, nm) {
    nchild = 0
    nent = 0
    split("", ctag); split("", cval); split("", corig); split("", cent)
    n = split(children_str, arr, "\n")
    for (i = 1; i <= n; i++) {
        s = arr[i]
        if (s == "") continue
        if (strict && substr(s, 1, 1) == "&") {
            e = substr(s, 2)
            if (substr(e, length(e), 1) == ";") e = substr(e, 1, length(e) - 1)
            if (bad_name(e)) {
                parseerror("非法实体名: " s "（只接受 XML Name 字符）")
                continue
            }
            cent[++nent] = e
            continue
        }
        p = index(s, "=")
        nm = (p == 0) ? s : substr(s, 1, p - 1)
        if (strict && bad_name(nm)) {
            parseerror("非法子元素标签: " nm "（只接受 XML Name 字符）")
            continue
        }
        ctag[++nchild] = nm
        cval[nchild] = corig[nchild] = (p == 0) ? "" : substr(s, p + 1)
    }
}

# 点位块渲染（add-data / add-io 共用）：<nm head> + 子元素行 + 实体引用行 + </nm>，逐行写入 inject[]。
# 子元素空值渲染成对空标签(<Bd></Bd>)，与 Go add-data/add-io 的 PairedEmpty 口径一致；
# 实体引用行只在 add-io(strict=1) 传入 &NAME; 时才有。
function inject_point_block(ln, ind1, nm, head,  i) {
    inject[ln, ++injectn[ln]] = ind1 "<" nm head ">"
    for (i = 1; i <= nchild; i++)
        inject[ln, ++injectn[ln]] = ind1 step_indent() "<" ctag[i] ">" encode(cval[i]) "</" ctag[i] ">"
    for (i = 1; i <= nent; i++)
        inject[ln, ++injectn[ln]] = ind1 step_indent() "&" cent[i] ";"
    inject[ln, ++injectn[ln]] = ind1 "</" nm ">"
}

# 把点位块插到 anchor 下（add-data / add-io 共用）；anchor 为自闭合/同行成对标签时先局部展开。
# 返回 1=已插入，0=同名直接子节点已存在(幂等 no-op)，-1=anchor 形态不支持(已 parseerror)。
function insert_point_block(id, nm, head, what,  c, ln, t, closeind, insline) {
    for (c = id + 1; c <= nrec; c++) {
        if (dep[c] <= dep[id]) break
        if (par[c] != id) continue
        if (tg[c] == nm) break
    }
    if (c <= nrec && c > id && par[c] == id && tg[c] == nm) return 0
    if (slf[id] || st[id] == en[id]) {
        if (!element_only(st[id], id)) {
            parseerror("第 " st[id] " 行 <" tg[id] "> 与其它内容同行，暂不支持新增" what)
            return -1
        }
        t = curline(st[id])
        if (slf[id]) sub(/\/>[ \t\r]*$/, ">", t)
        else sub(("</" tg[id] ">[ \t\r]*$"), "", t)
        closeind = ind[id]
        insline = st[id]
        deleted[insline] = 1
        inject[insline, ++injectn[insline]] = t
        inject_point_block(insline, ind[id] step_indent(), nm, head)
        inject[insline, ++injectn[insline]] = closeind "</" tg[id] ">"
    } else {
        ln = en[id]
        inject_point_block(ln, child_indent(id), nm, head)
    }
    return 1
}

# 数据点位：<name type="data" attrs...> + 子元素 + </name>（与重构前逐字节一致）。
function op_add_data(  id, nm, extra, r) {
    select_sel()
    if (nsel == 0) { outln("! anchor 无匹配: " sel); exit(2) }
    nm = name
    extra = attrs
    if (extra != "") extra = " " extra
    strict = 0
    parse_children()
    for (id = 1; id <= nrec; id++) {
        if (!selmark[id]) continue
        r = insert_point_block(id, nm, " type=\"data\"" extra, "数据点位")
        if (r == 0) {
            outln("- 数据点位 <" nm "> 已存在于 <" tg[id] "> 下")
            continue
        }
        if (r < 0) continue
        changed = 1
        outln("+ 新增数据点位 <" nm "> → <" tg[id] ">")
    }
    finish()
}

# Bd=auto（仅 add-io；口径同 Go inferBd）：优先沿用 anchor 下已有 IO 点位的 <Bd> 文本
# （直接子节点里首个非空），否则按腔室号推断（文件根标签末尾数字，ChN → N*100）；都推不出则留空。
function infer_bd(id,  c, k, ch, n) {
    for (c = id + 1; c <= nrec; c++) {
        if (dep[c] <= dep[id]) break
        if (par[c] != id) continue
        for (k = c + 1; k <= nrec; k++) {
            if (dep[k] <= dep[c]) break
            if (par[k] != c) continue
            if (tg[k] == "Bd" && val[k] != "") return val[k]
        }
    }
    ch = tg[root_of(id)]
    n = ""
    while (ch ~ /[0-9]$/) {
        n = substr(ch, length(ch), 1) n
        ch = substr(ch, 1, length(ch) - 1)
    }
    if (n == "") return ""
    return sprintf("%d", (n + 0) * 100)
}

# 按 anchor 逐个解析 Bd=auto：同一文件命中多个 anchor 时各自推断，不复用上一个 anchor 的结果。
function resolve_auto_bd(id,  i) {
    for (i = 1; i <= nchild; i++)
        cval[i] = (ctag[i] == "Bd" && corig[i] == "auto") ? infer_bd(id) : corig[i]
}

# IO 点位：<name attrs...> + 子元素 + [&NAME;] + </name>；与 add-data 共用块渲染与插入，
# 差别是不注入 type="data"、支持 Bd=auto 与尾随 &NAME; 实体引用。
# 参数非法或编辑过程出错一律拒绝输出（退出码 2、不写盘），不把部分结果当成成功。
function op_add_io(  id, nm, extra, r, nlogs, logs) {
    select_sel()
    if (nsel == 0) { outln("! anchor 无匹配: " sel); exit(2) }
    nm = name
    if (bad_name(nm)) { outln("! 非法点位名: " nm "（只接受 XML Name 字符）"); exit(2) }
    if (bad_attrs(attrs)) {
        outln("! 属性串格式不合法（应形如 name=\"value\"，值内不能有裸 < > 或换行）: " attrs)
        exit(2)
    }
    strict = 1
    parse_children()
    if (errcount > 0) { outln("! 参数有误，不修改 " file); exit(2) }
    extra = attrs
    if (extra != "") extra = " " extra
    for (id = 1; id <= nrec; id++) {
        if (!selmark[id]) continue
        resolve_auto_bd(id)
        r = insert_point_block(id, nm, extra, " IO 点位")
        if (r == 0) {
            outln("- IO 点位 <" nm "> 已存在于 <" tg[id] "> 下")
            continue
        }
        if (r < 0) continue
        changed = 1
        # 先攒着：只要有一个 anchor 出错就整体拒绝，不能先打印"已新增"再宣布失败。
        logs[++nlogs] = "+ 新增 IO 点位 <" nm "> → <" tg[id] ">"
    }
    if (errcount > 0) { outln("! 编辑过程有 " errcount " 处错误，不输出结果"); exit(2) }
    for (r = 1; r <= nlogs; r++) outln(logs[r])
    finish()
}

# 在选区末尾追加一行实体引用 &NAME;（配置里的 SimulatedFlag_* 就是这种）。
# 幂等键是实体名：选区行区间内已有同一引用即 no-op；注释/CDATA 里的同名引用不算
# （与 scan() 一样按跨行状态机跳过，避免把注释掉的相邻节点误判成已有）。
function node_has_entity(id, want,  ln, s, t, i, j, incomment, incdata) {
    incomment = 0
    incdata = 0
    for (ln = st[id]; ln <= en[id]; ln++) {
        s = curline(ln)
        t = ""
        i = 1
        while (i <= length(s)) {
            if (incomment) {
                j = index(substr(s, i), "-->")
                if (j == 0) { i = length(s) + 1; break }
                i = i + j + 2
                incomment = 0
                continue
            }
            if (incdata) {
                j = index(substr(s, i), "]]>")
                if (j == 0) { i = length(s) + 1; break }
                i = i + j + 2
                incdata = 0
                continue
            }
            if (substr(s, i, 4) == "<!--") { incomment = 1; i += 4; continue }
            if (substr(s, i, 9) == "<![CDATA[") { incdata = 1; i += 9; continue }
            t = t substr(s, i, 1)
            i++
        }
        if (index(t, "&" want ";") > 0) return 1
    }
    return 0
}

function op_add_entity(  id, ln, t, closeind) {
    select_sel()
    if (nsel == 0) { outln("! anchor 无匹配: " sel); exit(2) }
    if (entity == "") { outln("! 缺少实体名"); exit(2) }
    for (id = 1; id <= nrec; id++) {
        if (!selmark[id]) continue
        if (node_has_entity(id, entity)) {
            outln("- 实体 &" entity "; 已存在于 <" tg[id] ">")
            continue
        }
        if (slf[id] || st[id] == en[id]) {
            if (!element_only(st[id], id)) {
                parseerror("第 " st[id] " 行 <" tg[id] "> 与其它内容同行，暂不支持添加实体引用")
                continue
            }
            t = curline(st[id])
            if (slf[id]) sub(/\/>[ \t\r]*$/, ">", t)
            else sub(("</" tg[id] ">[ \t\r]*$"), "", t)
            closeind = ind[id]
            deleted[st[id]] = 1
            inject[st[id], ++injectn[st[id]]] = t
            inject[st[id], ++injectn[st[id]]] = ind[id] step_indent() "&" entity ";"
            inject[st[id], ++injectn[st[id]]] = closeind "</" tg[id] ">"
        } else {
            ln = en[id]
            inject[ln, ++injectn[ln]] = child_indent(id) "&" entity ";"
        }
        changed = 1
        outln("+ 新增实体 &" entity "; → <" tg[id] ">")
    }
    finish()
}

# ---------------- 索引 op：从 master DTD 找 Control/Interlock 片段 ----------------

function resolve_path(base, p) {
    if (substr(p, 1, 1) == "/") return p
    if (substr(p, 1, 2) == "./") p = substr(p, 3)
    return base "/" p
}

function file_exists(path,  t) {
    if ((getline t < path) < 0) { close(path); return 0 }
    close(path)
    return 1
}

# 去掉 <!-- ... -->（可跨行）；未闭合注释丢弃其后全部内容。
function strip_comments(s,  a, b) {
    while ((a = index(s, "<!--")) > 0) {
        b = index(substr(s, a + 4), "-->")
        if (b == 0) { s = substr(s, 1, a - 1); break }
        s = substr(s, 1, a - 1) substr(s, a + b + 6)
    }
    return s
}

# 去掉 <![CDATA[ ... ]]>（可跨行）；未闭合的 CDATA 丢弃其后全部内容。
# 配置里有用它包内容当注释的写法，正文引用统计必须与 Go(整段跳过)一致。
function strip_cdata(s,  a, b) {
    while ((a = index(s, "<![CDATA[")) > 0) {
        b = index(substr(s, a + 9), "]]>")
        if (b == 0) { s = substr(s, 1, a - 1); break }
        s = substr(s, 1, a - 1) substr(s, a + b + 11)
    }
    return s
}

# 只输出 master 正文里实际引用的 &Ctrl_/&Intlk_ 片段（被注释或 CDATA 包住的引用不算），
# 与 Go 的 config.FragmentFiles 口径一致；顺序按正文首次引用顺序。
function op_index(  master, base, i, line, s, ent, path, kind, f, id, mcount, mlines,
                    body, r, refs, seen, url) {
    master = cfg "/Control/Control_config.xml"
    if (!file_exists(master)) { outln("! 找不到 master: " master); exit(2) }
    # 先单独读入 master 的行，避免后续 load(片段) 覆盖 lines[]
    mcount = 0
    while ((getline line < master) > 0) { mcount++; mlines[mcount] = line }
    close(master)
    base = master
    sub(/\/[^\/]*$/, "", base)
    if (base == "") base = "."

    # 1) 正文引用：拼接后去注释与 CDATA，按出现顺序收集 &Name;（去重）
    body = ""
    for (i = 1; i <= mcount; i++) body = body mlines[i] "\n"
    body = strip_comments(body)
    body = strip_cdata(body)
    r = 0
    while (match(body, /&[A-Za-z0-9_]+;/)) {
        s = substr(body, RSTART + 1, RLENGTH - 2)
        body = substr(body, RSTART + RLENGTH)
        if (!(s in seen)) { seen[s] = 1; refs[++r] = s }
    }

    # 2) 声明表：name -> SYSTEM 路径
    for (i = 1; i <= mcount; i++) {
        line = mlines[i]
        while (match(line, /<!ENTITY[ \t]+[A-Za-z0-9_]+[ \t]+SYSTEM[ \t]+"[^"]*"/)) {
            s = substr(line, RSTART, RLENGTH)
            line = substr(line, RSTART + RLENGTH)
            ent = s
            sub(/^<!ENTITY[ \t]+/, "", ent)
            sub(/[ \t].*/, "", ent)
            path = s
            sub(/.*SYSTEM[ \t]+"/, "", path)
            sub(/".*/, "", path)
            url[ent] = path
        }
    }

    # 3) 按正文引用顺序输出；只认 Control/Interlock 片段
    for (i = 1; i <= r; i++) {
        ent = refs[i]
        if (ent ~ /^Ctrl_/) kind = "control"
        else if (ent ~ /^Intlk_/) kind = "interlock"
        else continue
        if (!(ent in url)) continue
        f = resolve_path(base, url[ent])
        if (!file_exists(f)) continue
        load(f)
        scan()
        for (id = 1; id <= nrec; id++) {
            if (dep[id] != 0) continue
            printf "%s\t%s\t%s\t%s\t%s\n", kind, ent, tg[id], cl[id], f
        }
    }
    exit(0)
}

# ---------------- 主入口 ----------------
BEGIN {
    op = ENVIRON["ACU_OP"]
    file = ENVIRON["ACU_FILE"]
    sel = ENVIRON["ACU_SEL"]
    name = ENVIRON["ACU_NAME"]
    value = ENVIRON["ACU_VALUE"]
    oldv = ENVIRON["ACU_OLD"]
    cls = ENVIRON["ACU_CLASS"]
    tag = ENVIRON["ACU_TAG"]
    attrs = ENVIRON["ACU_ATTRS"]
    children_str = ENVIRON["ACU_CHILDREN"]
    entity = ENVIRON["ACU_ENTITY"]
    comment = ENVIRON["ACU_COMMENT"]
    noeol = (ENVIRON["ACU_NOEOL"] == "1")
    cfg = ENVIRON["ACU_CONFIG"]
    if (cfg == "") cfg = "config"

    errcount = 0
    changed = 0
    strict = 0
    step_ok = 0
    step_str = "    "

    if (op == "index") op_index()

    if (file == "") { outln("! 缺少 ACU_FILE"); exit(2) }
    if (load(file) == 0) { outln("! 文件为空: " file); exit(2) }
    scan()
    if (errcount > 0 && op ~ /^(add-method|del-method|set-method|set-class|del-class|del-node|add-node|add-data|add-io|add-entity)$/) {
        outln("! 解析有 " errcount " 处告警，为安全起见不修改 " file)
        exit(2)
    }

    if (op == "check") {
        if (nrec == 0) { outln("! 没有解析到任何元素"); exit(2) }
        exit(errcount > 0 ? 2 : 0)
    }
    if (op == "docinfo") op_docinfo()
    if (op == "count-class") op_count_class()
    if (op == "nodes") op_nodes()
    if (op == "methods") op_methods()
    if (op == "has-method") op_has_method()
    if (op == "add-method") op_add_method()
    if (op == "del-method") op_del_method()
    if (op == "set-method") op_set_method()
    if (op == "set-class") op_set_class()
    if (op == "del-class") op_del_class()
    if (op == "del-node") op_del_node()
    if (op == "add-node") op_add_node()
    if (op == "add-data") op_add_data()
    if (op == "add-io") op_add_io()
    if (op == "add-entity") op_add_entity()

    outln("! 未知 op: " op)
    exit(2)
}
