#!/usr/bin/env bash
set -euo pipefail
umask 022
install_node() {
local node="" operation=standalone
while (($#)); do
  case "$1" in
    --node) node=$2 ;;
    --operation) operation=$2 ;;
    *) echo "Unknown argument: $1" >&2; return 2 ;;
  esac
  shift 2
done
[[ $EUID == 0 && $operation == standalone && $node =~ ^([a-z0-9][a-z0-9-]*\.)+[a-z]{2,}$ && $node != www.cloudflare.com ]] || {
  echo 'Run as root with --operation standalone --node proxy.example.com' >&2
  return 2
}
base=/opt/fluxgate443
print_clients() {
  local link index=0 png_tmp
  local labels=("通用" "低延迟" "加密")
  while IFS= read -r link; do
    printf '\n%s\n' "${labels[$index]}"
    if [[ $index != 2 ]]; then
      printf '%s' "$link" | qrencode -t ANSIUTF8 -l L -m 2
    fi
    printf '%s\n' "$link"
    if [[ $index == 2 ]]; then
      png_tmp=$(mktemp "$base/.encrypted-xhttp.XXXXXX")
      if printf '%s' "$link" | qrencode -t PNG -s 5 -m 4 -l L -o "$png_tmp" &&
         mv -f -- "$png_tmp" "$base/encrypted-xhttp.png"; then
        printf 'Encrypted QR PNG: %s\n' "$base/encrypted-xhttp.png"
        if [[ -t 1 && ${FLUXGATE_QR_INLINE:-${TERM_PROGRAM:-iTerm.app}} == iTerm.app ]]; then
          printf '\033]1337;File=inline=1;width=420px;preserveAspectRatio=1:'
          base64 -w 0 "$base/encrypted-xhttp.png"
          printf '\a\n'
        fi
      else
        rm -- "$png_tmp"
        echo 'Could not save encrypted QR PNG' >&2
        return 1
      fi
    fi
    index=$((index + 1))
  done < "$base/clients.txt"
}
if [[ -e $base ]]; then
  if [[ -f $base/clients.txt ]] && command -v qrencode >/dev/null && python3 - "$base/clients.txt" "$node" <<'PYVERIFY'
import sys
from urllib.parse import urlsplit
with open(sys.argv[1]) as f:
    links = f.read().splitlines()
if len(links) != 3 or any(urlsplit(link).scheme != 'vless' or urlsplit(link).hostname != sys.argv[2] for link in links):
    sys.exit(1)
PYVERIFY
  then
    echo "Existing installation found. Reprinting saved client links and QR codes."
    print_clients
    return 0
  fi
  echo "Existing installation is incomplete or belongs to another node. Preserving $base." >&2
  return 1
fi
enc=$node
[[ ! -e $base && -d /run/systemd/system ]] || { echo "Requires systemd and unused $base"; return 1; }
case $(dpkg --print-architecture) in
 amd64) arch=amd64; zip=64
 fg=057201b459247e314373ec0cabc4412780742858ee7a67fb4a55ae843f66d458
 xr=b651f7e1d9966ee2c1b1ee1bf8b52c72771824d3065dce96bbc8bcc19ed95f82 ;;
 arm64) arch=arm64; zip=arm64-v8a
 fg=1e2a09da5a231ffe85acf8e03869863b8fda12d3f2fffee5ab2baea468523919
 xr=64ed6858982a7f5eb85d88b811089063bd4f17561f4c8f44e0f1dc8e6f6430be ;;
 *) return 2 ;;
esac
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y curl ca-certificates python3 unzip certbot iproute2 qrencode
if [[ -n $(ss -lntH '( sport = :80 or sport = :443 or sport = :8443 or sport = :8444 or sport = :8445 or sport = :8446 )') ]]; then
 echo 'Required TCP ports busy'; return 1
fi
tmp=$(mktemp -d)
trap 'rm -r -- "$tmp"' EXIT
cd "$tmp"
curl -fLsS --retry 3 https://github.com/ai-workspace-xstream/fluxgate/releases/download/v0.2.2/fluxgate-linux-$arch -o fluxgate
curl -fLsS --retry 3 https://github.com/XTLS/Xray-core/releases/download/v26.11.9/Xray-linux-$zip.zip -o xray.zip
printf '%s  fluxgate\n%s  xray.zip\n' "$fg" "$xr" | sha256sum -c -
unzip -q xray.zip xray
chmod 755 xray fluxgate
./fluxgate version
./xray version
for user in fg443 xr443; do
 if getent passwd "$user" || [[ -e /etc/systemd/system/$user.service ]]; then echo "Existing $user"; return 1; fi
done
[[ ! -e /etc/letsencrypt/renewal/fg443-$node.conf ]] || { echo 'Certificate name already in use'; return 1; }
certbot certonly --standalone --disable-hook-validation --pre-hook 'if systemctl is-active --quiet fg443; then systemctl stop fg443; fi' \
 --post-hook 'if test -f /etc/systemd/system/fg443.service; then systemctl start fg443; fi' \
 --deploy-hook 'if test -x /opt/fluxgate443/refresh-cert; then /opt/fluxgate443/refresh-cert && systemctl restart xr443; fi' \
 --non-interactive --agree-tos --register-unsafely-without-email --cert-name "fg443-$node" -d "$node"
umask 077
install -d -m755 "$base"
install -m755 xray fluxgate "$base/"
cd "$base"
for user in fg443 xr443; do
 useradd --system --user-group --no-create-home --shell /usr/sbin/nologin "$user"
 install -d -m750 -g "$user" "$user"
done
cat >refresh-cert <<'EOF'
#!/bin/sh
set -eu
cd /opt/fluxgate443
for user in fg443 xr443; do
 for file in fullchain.pem privkey.pem; do
  install -m640 -g "$user" "$RENEWED_LINEAGE/$file" "$user/$file.new"
  mv "$user/$file.new" "$user/$file"
 done
done
EOF
chmod 700 refresh-cert
RENEWED_LINEAGE=/etc/letsencrypt/live/fg443-$node ./refresh-cert
cat >fg443/Fluxgatefile <<EOF
{
    http_port 80
    https_port 443
    l4_split {
        listen :443
        https_handoff loopback
        https_loopback 127.0.0.1:8444
        default https
        non_tls close
        sni_passthrough reality {
            server_names www.cloudflare.com
            local 127.0.0.1:8443
        }

    }
}
$node {
    tls $base/fg443/fullchain.pem $base/fg443/privkey.pem
    @encrypted path /encrypted /encrypted/*
    handle @encrypted {
        reverse_proxy 127.0.0.1:8445 {
            flush_interval -1
            transport http {
                versions h2c 2
            }
        }
    }
    @xhttp path /split /split/*
    @root path /split
    rewrite @root /split/
    handle @xhttp {
        reverse_proxy 127.0.0.1:8446 {
            flush_interval -1
            transport http {
                versions h2c 2
            }
        }
    }
    respond "OK"
}
EOF
python3 - "$node" <<'PY'
import json, re, secrets, subprocess, sys, uuid
from urllib.parse import urlencode, quote
host=sys.argv[1]
enc=host
cover='www.cloudflare.com'
vision='xtls-rprx-vision'
uid=str(uuid.uuid4())
sid=secrets.token_hex(8)
def generate(command):
    return subprocess.check_output(['./xray',command],text=True)
private,public=[line.split(': ',1)[1] for line in generate('x25519').splitlines()[:2]]
decrypt,encrypt=re.findall(r'"(?:decryption|encryption)"\s*:\s*"([^"]+)"', generate('vlessenc'))[-2:]
def inbound(port,stream,decryption='none'):
    client=dict(id=uid)
    if port!=8446:
        client['flow']=vision
    return dict(listen='127.0.0.1',port=port,protocol='vless',settings=dict(clients=[client],decryption=decryption),streamSettings=stream)
xhttp=dict(network='xhttp',xhttpSettings=dict(path='/split'))
reality=dict(network='raw',security='reality',realitySettings=dict(target=cover+':443',serverNames=[cover],privateKey=private,shortIds=[sid]))
cert='/opt/fluxgate443/xr443/'
tls=dict(security='tls',tlsSettings=dict(alpn=['h2'],certificates=[dict(certificateFile=cert+'fullchain.pem',keyFile=cert+'privkey.pem')]))
config=dict(inbounds=[inbound(8446,xhttp),inbound(8443,reality),inbound(8445,dict(network='xhttp',xhttpSettings=dict(path='/encrypted')),decrypt)],outbounds=[dict(protocol='freedom')])
with open('xr443/server.json','w') as f:
    json.dump(config,f,indent=2)
def link(label,**query):
    return f'vless://{uid}@{host}:443?'+urlencode(query)+'#'+quote(host+'-'+label)
common=dict(type='xhttp',security='tls',path='/split',mode='auto',alpn='h2')
with open('clients.txt','w') as f:
    print(link('通用',**common,host=host,sni=host,encryption='none',fp='chrome'),file=f)
    print(link('低延迟',type='tcp',security='reality',encryption='none',flow=vision,sni=cover,pbk=public,sid=sid,fp='chrome'),file=f)
    print(link('加密',**{**common,'path':'/encrypted'},host=enc,sni=enc,encryption=encrypt,flow=vision),file=f)
PY
chgrp fg443 fg443/Fluxgatefile
chgrp xr443 xr443/server.json
chmod 640 fg443/Fluxgatefile xr443/server.json
runuser -u xr443 -- ./xray run -test -config "$base/xr443/server.json"
runuser -u fg443 -- ./fluxgate validate -c "$base/fg443/Fluxgatefile" --offline
for user in xr443 fg443; do
 command="$base/xray run -config $base/xr443/server.json"
 caps=''
 if [[ $user == fg443 ]]; then
   command="$base/fluxgate run -c $base/fg443/Fluxgatefile"
   caps=CAP_NET_BIND_SERVICE
 fi
 cat >"/etc/systemd/system/$user.service" <<EOF
[Unit]
Description=Standalone 443 $user
After=network-online.target
Wants=network-online.target
[Service]
User=$user
Group=$user
ExecStart=$command
AmbientCapabilities=$caps
CapabilityBoundingSet=$caps
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
Restart=on-failure
RestartSec=5
LimitNOFILE=65536
[Install]
WantedBy=multi-user.target
EOF
 chmod 644 "/etc/systemd/system/$user.service"
done
systemctl daemon-reload
systemctl enable --now xr443 fg443 certbot.timer
sleep 3
systemctl is-active --quiet xr443
systemctl is-active --quiet fg443
curl --noproxy '*' --resolve "$node:443:127.0.0.1" --max-time 8 -fsS "https://$node/"
echo "Private client links and QR codes:"
print_clients
echo "Read these links again with: cat $base/clients.txt"
}
install_node "$@" </dev/null
