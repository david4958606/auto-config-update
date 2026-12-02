package xmldoc

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// countEntities 递归统计树里名为 name 的实体引用节点数。
func countEntities(nodes []*Node, name string) int {
	n := 0
	for _, nd := range nodes {
		if nd.IsEntity && nd.EntName == name {
			n++
		}
		n += countEntities(nd.Children, name)
	}
	return n
}

// find 深度优先找到第一个标签为 tag 的元素。
func find(nodes []*Node, tag string) *Node {
	for _, nd := range nodes {
		if nd.Tag == tag {
			return nd
		}
		if g := find(nd.Children, tag); g != nil {
			return g
		}
	}
	return nil
}

func mustParse(t *testing.T, path string) *Document {
	t.Helper()
	src, err := os.ReadFile(path)
	if err != nil {
		t.Fatalf("读取 %s: %v", path, err)
	}
	doc, err := Parse(src)
	if err != nil {
		t.Fatalf("解析 %s: %v", path, err)
	}
	return doc
}

// writeFixture 在 t.TempDir() 下写一份自包含夹具并返回文件路径，
// 避免依赖仓库根目录的 config/（该目录被 .gitignore 的 /config* 忽略）。
func writeFixture(t *testing.T, name, content string) string {
	t.Helper()
	path := filepath.Join(t.TempDir(), name)
	if err := os.WriteFile(path, []byte(content), 0o644); err != nil {
		t.Fatalf("写入夹具 %s: %v", path, err)
	}
	return path
}

func TestParseControlCh1(t *testing.T) {
	// 自包含夹具：根为 ITO 实例，内含 36 处 &Simulated_Ch1; 实体引用
	// (首个子节点即实体)、一个自闭合方法与一个带文本方法。
	var b strings.Builder
	b.WriteString(`<Ch1 class="ITO" type="instance" alias="/Control/Ch1Exports/Ch1">` + "\n")
	for i := 0; i < 36; i++ {
		b.WriteString("    &Simulated_Ch1;\n")
	}
	b.WriteString(`    <enableITO type="method"/>` + "\n")
	b.WriteString(`    <exportState type="method">/IO/Ch1Exports/State</exportState>` + "\n")
	b.WriteString("</Ch1>\n")

	doc := mustParse(t, writeFixture(t, "Control_Ch1", b.String()))

	if len(doc.Roots) != 1 {
		t.Fatalf("顶层元素数 = %d, 期望 1", len(doc.Roots))
	}
	root := doc.Roots[0]

	if root.Tag != "Ch1" {
		t.Errorf("根标签 = %q, 期望 Ch1", root.Tag)
	}
	if root.Class() != "ITO" {
		t.Errorf("根 class = %q, 期望 ITO", root.Class())
	}
	if got := root.Attr("alias"); got != "/Control/Ch1Exports/Ch1" {
		t.Errorf("根 alias = %q", got)
	}

	// 字节区间必须恰好覆盖 <Ch1 ...>...</Ch1>。
	raw := doc.Raw(root)
	if !strings.HasPrefix(raw, "<Ch1 ") {
		t.Errorf("根原文未以 <Ch1 开头: %.20q", raw)
	}
	if !strings.HasSuffix(raw, "</Ch1>") {
		t.Errorf("根原文未以 </Ch1> 结尾: ...%q", raw[max(0, len(raw)-10):])
	}
	if root.CloseStart <= root.Start {
		t.Errorf("CloseStart(%d) 应在 Start(%d) 之后", root.CloseStart, root.Start)
	}
	if !strings.HasPrefix(string(doc.Src[root.CloseStart:]), "</Ch1>") {
		t.Errorf("CloseStart 未指向 </Ch1>")
	}

	// 实体容忍：夹具里 36 处 &Simulated_Ch1; 应全部作为实体节点保留。
	if got := countEntities(doc.Roots, "Simulated_Ch1"); got != 36 {
		t.Errorf("Simulated_Ch1 实体节点数 = %d, 期望 36", got)
	}

	// 首个子节点即实体引用(夹具第 2 行 &Simulated_Ch1;)。
	if len(root.Children) == 0 || !root.Children[0].IsEntity || root.Children[0].EntName != "Simulated_Ch1" {
		t.Errorf("根首个子节点应为实体 Simulated_Ch1")
	}

	// 自闭合识别：<enableITO type="method"/>。
	e := find(doc.Roots, "enableITO")
	if e == nil {
		t.Fatal("未找到 enableITO")
	}
	if !e.SelfClose {
		t.Errorf("enableITO 应为自闭合")
	}
	if e.CloseStart != -1 {
		t.Errorf("自闭合节点 CloseStart 应为 -1, got %d", e.CloseStart)
	}
	if r := doc.Raw(e); r != `<enableITO type="method"/>` {
		t.Errorf("enableITO 原文 = %q", r)
	}

	// 带文本的方法节点：字节区间覆盖首尾标签与文本。
	x := find(doc.Roots, "exportState")
	if x == nil {
		t.Fatal("未找到 exportState")
	}
	if r := doc.Raw(x); r != `<exportState type="method">/IO/Ch1Exports/State</exportState>` {
		t.Errorf("exportState 原文 = %q", r)
	}
}

// 多顶层元素片段(实体体)：应解析出 Ch1 与 Ch4 两个根。
func TestParseMultiRootFragment(t *testing.T) {
	src := `<Ch1 class="ITO" type="instance" alias="/Control/Ch1Exports/Ch1">
    &Simulated_Ch1;
</Ch1>
<Ch4 class="ITO" type="instance" alias="/Control/Ch4Exports/Ch4">
    &Simulated_Ch4;
</Ch4>
`
	doc := mustParse(t, writeFixture(t, "IO_Motor", src))
	if len(doc.Roots) != 2 {
		t.Fatalf("多顶层片段顶层元素数 = %d, 期望 2", len(doc.Roots))
	}
	if doc.Roots[0].Tag != "Ch1" || doc.Roots[1].Tag != "Ch4" {
		t.Errorf("顶层标签 = [%s %s], 期望 [Ch1 Ch4]", doc.Roots[0].Tag, doc.Roots[1].Tag)
	}
}

// 注释里含类标签文本不应干扰解析(如 <!--<exportMatIncrement ...>-->)。
func TestCommentTolerance(t *testing.T) {
	src := []byte(`<A><!-- <fake attr="x"/> --><real type="method">v</real></A>`)
	doc, err := Parse(src)
	if err != nil {
		t.Fatalf("解析失败: %v", err)
	}
	root := doc.Roots[0]
	if len(root.Children) != 1 || root.Children[0].Tag != "real" {
		t.Fatalf("注释未被跳过, children=%d", len(root.Children))
	}
}

// CDATA 段应整段忽略(用于把内容当注释)，且内容里的 '>'、']>' 不得误截断。
func TestCDATATolerance(t *testing.T) {
	cases := []string{
		`<A><![CDATA[ 纯文本 ]]><real type="method">v</real></A>`,
		`<A><![CDATA[<fake attr="x">bar</fake>]]><real type="method">v</real></A>`, // 含 '>'
		`<A><![CDATA[ a]>b ]]><real type="method">v</real></A>`,                    // 含 ']>'
	}
	for i, s := range cases {
		doc, err := Parse([]byte(s))
		if err != nil {
			t.Fatalf("case %d 解析失败: %v", i, err)
		}
		root := doc.Roots[0]
		if root.Text != "" {
			t.Errorf("case %d: CDATA 内容泄漏到父节点文本: %q", i, root.Text)
		}
		if len(root.Children) != 1 || root.Children[0].Tag != "real" {
			t.Fatalf("case %d: CDATA 未被整段跳过, children=%d", i, len(root.Children))
		}
	}
}

// TestCDATAMultiline 跨行 CDATA(wrap 用来包住一段节点区间当注释)同样按 "]]>" 精确结束，
// 内部节点不建树；与 shell/acu.awk 的跳过逻辑口径一致。
func TestCDATAMultiline(t *testing.T) {
	src := `<R>
  <Wrapped>
    <![CDATA[
    <fake class="PhyHeater" type="instance">
      <sub type="method">v</sub>
    </fake>
    ]]>
  </Wrapped>
  <real type="method">v</real>
</R>`
	doc, err := Parse([]byte(src))
	if err != nil {
		t.Fatalf("解析失败: %v", err)
	}
	root := doc.Roots[0]
	if len(root.Children) != 2 || root.Children[0].Tag != "Wrapped" || root.Children[1].Tag != "real" {
		t.Fatalf("CDATA 未被整段跳过, children=%d", len(root.Children))
	}
	if n := len(root.Children[0].Children); n != 0 {
		t.Fatalf("CDATA 内部节点泄漏进树, children=%d", n)
	}
	if _, err := Parse([]byte("<R>\n<![CDATA[\n<fake/>\n</R>")); err == nil {
		t.Fatal("未闭合 CDATA 应报错")
	}
}

// TestPredefinedEntitiesDecodedIntoText 预定义实体/字符引用解码进文本，不建实体节点；
// 设备外部实体仍保留为实体节点。
func TestPredefinedEntitiesDecodedIntoText(t *testing.T) {
	src := "<R>\n  <m type=\"method\">(a &gt;= b)&amp;&amp;(c &lt; d)&#62;&#x3e;</m>\n  &SimulatedFlag_Ch2;\n</R>"
	doc, err := Parse([]byte(src))
	if err != nil {
		t.Fatal(err)
	}
	r := doc.Roots[0]
	m := FindChild(r, "m")
	want := "(a >= b)&&(c < d)>>"
	if m.Text != want || m.InnerText != want {
		t.Fatalf("Text=%q InnerText=%q, want %q", m.Text, m.InnerText, want)
	}
	if len(m.Children) != 0 {
		t.Fatalf("预定义实体不应建节点，got %d 个子节点", len(m.Children))
	}
	if countEntities(r.Children, "SimulatedFlag_Ch2") != 1 {
		t.Fatal("外部实体 &SimulatedFlag_Ch2; 应保留为实体节点")
	}
}
