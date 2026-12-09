package config

import (
	"testing"

	"addex/internal/xmldoc"
)

func TestResolveRequirePathCandidates(t *testing.T) {
	parse := func(src string) *xmldoc.Node {
		t.Helper()
		doc, err := xmldoc.Parse([]byte(src))
		if err != nil {
			t.Fatal(err)
		}
		return doc.Roots[0]
	}
	first := parse(`<Ch1><H class="Heater"><Leaf/></H></Ch1>`)
	first.Children[0].Removed = true
	idx := Indexes{"Control": {
		{Path: "removed", Root: first},
		{Path: "incomplete", Root: parse(`<Ch1><H class="Heater"/></Ch1>`)},
		{Path: "complete", Root: parse(`<Ch1><H class="Heater"><Group/><Group><Leaf/></Group></H></Ch1>`)},
		{Path: "master", Master: true, Root: parse(`<Control><Ch1><H class="Heater"><Group><Leaf/></Group></H></Ch1></Control>`)},
	}}
	file, node, logical := ResolveRequirePath(idx, "/Control/Ch1/{Heater}/Group/Leaf")
	if file != "complete" || node == nil || logical != "/Control/Ch1/H/Group/Leaf" {
		t.Fatalf("必须尝试完整候选并优先片段：%q %v %q", file, node, logical)
	}
	file, _, _ = ResolveRequirePath(idx, "/Control/Ch1/{Heater}/Leaf")
	if file != "" {
		t.Fatalf("不应命中已移除的子树：%q", file)
	}
	file, _, _ = ResolveRequirePath(idx, "/Control/{Heater}")
	if file != "" {
		t.Fatalf("首段不应深入其他腔室查找：%q", file)
	}
}

// TestResolveRequirePathSameTagSiblings 校验【同名兄弟实例】各带不同子节点时，逐层标签查找
// 必须回溯到能【完整命中】剩余路径的那个实例：
// <Platform><ChC><Data1/></ChC><ChC><Data2/></ChC></Platform> 里 /IO/Platform/ChC/Data2
// 必须命中第二个 ChC，而不是被第一个 ChC 挡住整条路径。
func TestResolveRequirePathSameTagSiblings(t *testing.T) {
	parse := func(src string) *xmldoc.Node {
		t.Helper()
		doc, err := xmldoc.Parse([]byte(src))
		if err != nil {
			t.Fatal(err)
		}
		return doc.Roots[0]
	}
	// 片段：两个同名 <ChC> 各带不同子节点。
	frag := parse(`<Platform><ChC><Data1><X/></Data1></ChC><ChC><Data2><Y/></Data2></ChC></Platform>`)
	// 两个实例都带 Data2：按文档顺序取首条完整命中。
	dup := parse(`<DupPlatform><ChC><Data2/></ChC><ChC><Data2/></ChC></DupPlatform>`)
	// 首个实例已标记删除：不得被当作命中。
	gone := parse(`<GonePlatform><ChC><Data1/></ChC><ChC><Data2/></ChC></GonePlatform>`)
	gone.Children[0].Removed = true
	// master 正文：同名 <ChC> 同样各带不同子节点，校验片段无完整命中时的回退。
	body := parse(`<IO><Platform><ChC><Data1/></ChC><ChC><Data3/></ChC></Platform></IO>`)

	idx := Indexes{"IO": {
		{Path: "frag.xml", Root: frag},
		{Path: "dup.xml", Root: dup},
		{Path: "gone.xml", Root: gone},
		{Path: "master.xml", Master: true, Root: body},
	}}

	for _, tc := range []struct {
		name     string
		logical  string
		wantFile string
		wantNode *xmldoc.Node
	}{
		{"第二个实例的子节点", "/IO/Platform/ChC/Data2", "frag.xml", frag.Children[1].Children[0]},
		{"首个实例的子节点", "/IO/Platform/ChC/Data1", "frag.xml", frag.Children[0].Children[0]},
		{"深层回溯到后续实例", "/IO/Platform/ChC/Data2/Y", "frag.xml", frag.Children[1].Children[0].Children[0]},
		{"首个实例的深层", "/IO/Platform/ChC/Data1/X", "frag.xml", frag.Children[0].Children[0].Children[0]},
		{"片段无完整命中回退正文", "/IO/Platform/ChC/Data3", "master.xml", body.Children[0].Children[1].Children[0]},
		{"文档顺序取首条完整命中", "/IO/DupPlatform/ChC/Data2", "dup.xml", dup.Children[0].Children[0]},
		{"删除首个实例后仍命中后续实例", "/IO/GonePlatform/ChC/Data2", "gone.xml", gone.Children[1].Children[0]},
		{"已删除实例不算命中", "/IO/GonePlatform/ChC/Data1", "", nil},
		{"不跨实例拼接剩余路径", "/IO/Platform/ChC/Data1/Y", "", nil},
		{"不跨实例拼接剩余路径二", "/IO/Platform/ChC/Data2/X", "", nil},
		{"标签段不跨层", "/IO/Platform/ChC/X", "", nil},
	} {
		t.Run(tc.name, func(t *testing.T) {
			file, node, resolved := ResolveRequirePath(idx, tc.logical)
			if node != tc.wantNode {
				t.Fatalf("%s 命中节点 = %v, 期望 %v", tc.logical, node, tc.wantNode)
			}
			if file != tc.wantFile {
				t.Fatalf("%s 命中文件 = %q, 期望 %q", tc.logical, file, tc.wantFile)
			}
			if resolved != tc.logical {
				t.Fatalf("%s 纯标签路径应原样返回，got %q", tc.logical, resolved)
			}
			// ResolveLogical 是纯标签路径的实际实现，口径必须一致。
			lfile, lnode := ResolveLogical(idx, tc.logical)
			if lnode != tc.wantNode || lfile != tc.wantFile {
				t.Fatalf("ResolveLogical(%s) = (%q, %v), 期望 (%q, %v)", tc.logical, lfile, lnode, tc.wantFile, tc.wantNode)
			}
		})
	}
}
