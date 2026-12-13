# 单节点三线路共用 TCP 443

由我维护的前端代理 [Fluxgate v0.2.2](https://github.com/ai-workspace-xstream/fluxgate/releases/tag/v0.2.2)（基于 Cloudflare Pingora）根据 TLS SNI 分流，官方 [Xray-core v26.11.9](https://github.com/XTLS/Xray-core/releases/tag/v26.11.9) 负责 VLESS。两者在同一台 VPS 上独立运行，账号、密钥和配置均由本机生成。无需注册控制面或安装节点管理客户端。

## 快速开始

### 1. 准备域名

将节点域名的 **A 记录** 指向同一台 VPS 的公网 IPv4，DNS 使用仅解析模式。若有 AAAA 记录，也应指向这台机器并能从公网访问。在云防火墙和 VPS 主机防火墙开放入站 TCP 22、80 和 443。22 用于 SSH 管理，80 用于证书申请与续期及 HTTP 跳转，443 用于三条代理线路。SSH 使用自定义端口时同时开放该端口。

| 示例域名 | 用途 |
| --- | --- |
| proxy.example.com | 三条线路的连接地址，也是两条 XHTTP 线路的 SNI |

使用启用 systemd 和 IPv6 协议栈的全新 Debian 或 Ubuntu VPS，支持 amd64、arm64。确保 80、443 和 8443–8446 空闲。VPS 需能访问 GitHub、软件源、Let's Encrypt 和 REALITY 目标 www.cloudflare.com:443。

### 2. 独立节点

将示例域名替换为自己的主域名，以 root 执行。安装器通过 Certbot 自动同意 Let's Encrypt 服务条款，以无邮箱方式申请覆盖节点域名的证书。

```bash
curl -fsSL https://raw.githubusercontent.com/ai-workspace-xstream/Xray-examples/main/Pingora-443/install.sh | \
  bash -s -- --operation standalone --node proxy.example.com
```

也可在仓库根目录执行 `bash Pingora-443/install.sh --node proxy.example.com`。脚本校验两个固定版本的 SHA-256，生成随机 UUID、REALITY 密钥和 VLESS Encryption 密钥，创建独立系统账号并启用开机启动。已有安装目录时停止，避免覆盖原凭据。

### 3. 导入客户端

```bash
cat /opt/fluxgate443/clients.txt
```

安装完成后终端会显示三条链接及二维码输出。按行复制或扫描到支持对应协议的客户端。终端需要足够宽，避免加密线路的长二维码换行。二维码和链接均为私人凭据。三条链接共用一个 UUID，请作为私人凭据保管。建议使用与服务器同版本的官方 Xray-core 内核。旧客户端先试通用线路。

| 名称 | 协议 | Fluxgate 收到 ClientHello 后的去向 |
| --- | --- | --- |
| 通用 | VLESS + XHTTP + TLS | 本机 8444 终止 TLS，/split 经 h2c 转到 8446 |
| 低延迟 | VLESS + RAW + REALITY + Vision | www.cloudflare.com 透传到 8443 |
| 加密 | VLESS Encryption + XHTTP + TLS + Vision | 与普通线路共用 TLS，/encrypted 经 h2c 转到 8445 |

后端均监听 127.0.0.1。三个名称便于区分配置，实际延迟取决于网络。加密线路的客户端应保留完整的 mlkem768x25519plus 参数。

### XConnect 系统 VPN 隧道

三条线路使用同一套服务端配置，均可导入支持相应协议的 XConnect 客户端并选择隧道模式。建议使用支持 REALITY 和 VLESS Encryption 的新版 XConnect。普通线路可供旧客户端使用。

1. 在节点终端显示二维码或复制对应 VLESS 链接。在 XConnect 首页点击 **+**，选择扫码或读取剪贴板，分别导入通用、低延迟和加密线路。加密链接较长时可使用剪贴板导入。
2. 在设置中启用 **隧道模式**，选择导入的节点并点击 **启动**。首次使用时按系统提示授权 VPN。依次切换三条线路进行验证。
3. 每次连接后，用浏览器打开网页并检查出口 IP，确认流量经过节点。断开后确认系统网络恢复。其他 VPN 同时运行时可能影响路由，可先断开其他 VPN 再测试。

上面的客户端 JSON 模板仅配置本地 SOCKS 代理。使用 XConnect 时导入安装器生成的 VLESS 链接，由应用创建平台对应的系统 VPN 隧道，无需将 JSON 中的 SOCKS 入站改成 TUN。系统 VPN 权限、路由规则和平台支持情况会影响实际结果，需要在目标设备上逐条验证。

### 重新打印客户端二维码

在已安装节点上以 root 执行相同安装命令，并使用原节点域名。脚本识别已有安装后会重新显示三条链接和二维码，不重新生成凭据或更改服务。

```bash
curl -fsSL https://raw.githubusercontent.com/ai-workspace-xstream/Xray-examples/main/Pingora-443/install.sh | \
  bash -s -- --operation standalone --node proxy.example.com
```

也可以在安装节点上直接读取已有链接并生成二维码。

```bash
labels=("通用" "低延迟" "加密")
index=0
while IFS= read -r link; do
  printf '\n%s\n' "${labels[$index]}"
  printf '%s' "$link" | qrencode -t ANSIUTF8 -l L -m 2
  printf '%s\n' "$link"
  index=$((index + 1))
done < /opt/fluxgate443/clients.txt
```

安装命令同时生成 `/opt/fluxgate443/encrypted-xhttp.png`。PNG 使用每模块 5 像素和 4 模块留白，本示例的加密链接通常生成 765 × 765 像素的图片，实际尺寸随链接长度变化。终端仍以字符显示通用和低延迟二维码。加密码通过 iTerm2 内联图片显示，宽度为 420 像素。SSH 会话缺少 `TERM_PROGRAM` 时，脚本默认发送 iTerm2 图片。其他终端可打开保存的 PNG 扫描，也可以在安装命令的 `bash` 前加上 `FLUXGATE_QR_INLINE=off` 关闭内联图片。

上述命令使用 Bash。链接和二维码包含访问凭据，请勿公开。安装不完整或域名不匹配时脚本会停止并保留现有文件，需先排查后再继续。

## 手动配置模板

已用安装脚本部署的节点可直接使用上面的链接。手动部署时，将模板复制到仓库外，替换占位符。服务端同时加载三个入口，客户端任选一份启动。

| 文件 | 用途 |
| --- | --- |
| [Fluxgatefile](Fluxgatefile) | 监听公网 443，按 SNI 和路径分流 |
| [server.jsonc](server.jsonc) | Xray 服务端，仅监听本机 8443、8445 和 8446 |
| [client-xhttp.jsonc](client-xhttp.jsonc) | 通用 · XHTTP + TLS |
| [client-reality.jsonc](client-reality.jsonc) | 低延迟 · RAW + REALITY + Vision |
| [client-encrypted.jsonc](client-encrypted.jsonc) | 加密 · XHTTP + TLS + VLESS Encryption + Vision |

1. 把 Fluxgatefile 和客户端中所有 `proxy.example.com` 换成节点域名，调整 Fluxgatefile 的证书链和私钥路径。保留 REALITY 的 `www.cloudflare.com`，它用于 SNI 和回落目标。两条 XHTTP 由 Fluxgate 终止 TLS。
2. 用 `xray uuid` 生成一个 UUID，替换服务端三处和客户端的 `<UUID>`。
3. 运行 `xray x25519`。服务端 `<PRIVATE_KEY>` 填 PrivateKey，低延迟客户端 `<PUBLIC_KEY>` 填 Password (PublicKey)。用 `openssl rand -hex 8` 生成双方共用的 `<SHORT_ID>`。
4. 运行 `xray vlessenc`，选同一组 ML-KEM-768 的完整字符串。服务端 `<DECRYPTION>` 填 decryption，加密客户端 `<ENCRYPTION>` 填 encryption。保留算法前缀。

Fluxgate 和 Xray 使用独立服务账号。TLS 私钥仅供 Fluxgate 读取，服务端 JSON 仅供服务端 Xray 读取。不要提交填好凭据的文件。以下命令分别在服务端与客户端的配置目录执行。

```bash
# 服务端
fluxgate validate -c ./Fluxgatefile --offline
xray run -test -format json -config ./server.jsonc

# 客户端示例，三份配置共用本机 SOCKS 端口 1080
xray run -format json -config ./client-xhttp.jsonc
```

## 验证与维护

```bash
systemctl status fg443 xr443 certbot.timer
journalctl -u fg443 -u xr443 -n 40 --no-pager
curl -I http://proxy.example.com/
curl --http2 https://proxy.example.com/
```

替换域名后，预期 HTTP 返回 308，HTTPS 返回 OK。再逐条切换客户端，分别通过本地 SOCKS 端口测试，例如 `curl -x socks5h://127.0.0.1:1080 https://example.com/`。首页可访问只验证了通用入口的 HTTPS。

服务配置分别位于 `/opt/fluxgate443/fg443/Fluxgatefile` 和 `/opt/fluxgate443/xr443/server.json`。Certbot 续期时会短暂停止 Fluxgate 释放 80，更新证书后重启 Xray 并启动 Fluxgate。安排维护窗口执行 `certbot renew --dry-run --cert-name fg443-proxy.example.com` 验证续期。

停用时执行 `systemctl disable --now fg443 xr443`，再用 `certbot delete --cert-name fg443-proxy.example.com` 移除本示例证书及续期配置。先备份密钥和链接，再按需清理对应的两个 unit、账号和安装目录。
