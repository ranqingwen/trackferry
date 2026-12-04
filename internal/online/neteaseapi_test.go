package online

import (
	"net/url"
	"testing"
)

// 自建接口多半在内网（192.168.x），而平台的客户端按设计拒绝私网地址、也只认平台域名。
// 地址是这里的人自己填的，就该像他添加的音乐服务器一样能连上，不然搜索会一声不响地失败。
func TestNCMAddressIsReachableAsTyped(t *testing.T) {
	n := &Netease{Client: Client()}
	defer func() { _ = n.SetAPI("") }()
	if err := n.SetAPI("http://192.168.88.11:3030"); err != nil {
		t.Fatal(err)
	}
	u, err := url.Parse("http://192.168.88.11:3030/cloudsearch")
	if err != nil {
		t.Fatal(err)
	}
	if !allowed(u) {
		t.Fatal("守卫不认这个刚填进来的地址")
	}
	if !servers.has(HostPort(u)) {
		t.Fatal("拨号器还把它当私网挡着")
	}
}

// 换了地址，旧的就不该还留着通行证；清空地址也一样。
func TestNCMAddressChangesForgetTheOld(t *testing.T) {
	n := &Netease{Client: Client()}
	defer func() { _ = n.SetAPI("") }()
	if err := n.SetAPI("http://10.9.9.1:3030"); err != nil {
		t.Fatal(err)
	}
	if err := n.SetAPI("http://10.9.9.2:3030"); err != nil {
		t.Fatal(err)
	}
	if servers.has("10.9.9.1:3030") {
		t.Fatal("换地址后旧的还能连")
	}
	if !servers.has("10.9.9.2:3030") {
		t.Fatal("新地址没登记上")
	}
	if err := n.SetAPI(""); err != nil {
		t.Fatal(err)
	}
	if servers.has("10.9.9.2:3030") {
		t.Fatal("清空后还留着通行证")
	}
}
