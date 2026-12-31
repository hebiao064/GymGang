#!/bin/bash
# 在 Azure 上创建服务器和备份存储，并安装。先 az login。会产生费用，见 README。
# 用法：azure.sh 名称 Google客户端ID 联系方式 区域 App的Bundle ID
# 名称会成为网址：https://名称.区域.cloudapp.azure.com。再运行一次就是更新。
# 更新时漏填的沿用服务器上原来的，填 - 表示不要；区域不写是 westus2，要和安装时一样。
# Bundle ID 是给 Apple 登录用的，要和正式版 App 的一致。
set -euo pipefail
NAME=$1 GOOGLE=${2:-} CONTACT=${3:-} REGION=${4:-westus2} APPLE=${5:-}
GROUP=${GROUP:-gymgang} SIZE=${SIZE:-Standard_B2als_v2} DOMAIN=$NAME.$REGION.cloudapp.azure.com
SUB=$(az account show --query id -o tsv)
# 头一次安装，没有原来的可以沿用。别等机器建好、开始收费了才发现
if [ -z "$APPLE" ] || [ "${GOOGLE:--}$APPLE" = -- ]; then
  if ! az vm show -g "$GROUP" -n gymgang -o none 2>/dev/null; then
    echo "第五个参数要填 App 的 Bundle ID，否则 Apple 登录一律失败。不提供 Apple 登录就填 -，这时一定要有 Google 客户端 ID。什么都没有创建"; exit 1
  fi
fi
# 存储账号的名字全球不能重复，只能用小写字母和数字
STORE=${STORE:-gymgang$(printf %s "$SUB/$GROUP" | shasum | cut -c1-12)}
cd "$(dirname "$0")"

az group create -n "$GROUP" -l "$REGION" -o none
TEMP=$(mktemp -d)
trap 'rm -rf "$TEMP"' EXIT
# 备份放在服务器以外，另一个地区还有一份（GRS）。不能公开访问，也不能用密钥访问；删掉的 7 天内还能找回
storage() {
  az storage account create -g "$GROUP" -n "$STORE" -l "$REGION" --kind StorageV2 --sku "${STORE_SKU:-Standard_GRS}" --access-tier Cool \
    --https-only true --min-tls-version TLS1_2 --allow-blob-public-access false --allow-shared-key-access false -o none
  az storage account blob-service-properties update -g "$GROUP" -n "$STORE" --enable-delete-retention true --delete-retention-days 7 -o none
  az storage container-rm create -g "$GROUP" --storage-account "$STORE" -n backup -o none
}
machine() {
  if az vm show -g "$GROUP" -n gymgang -o none 2>/dev/null; then return; fi
  # 只开放网页端口，不开 SSH；维护用 az vm run-command。Azure 要求填 SSH 公钥，给一把用完就扔的
  ssh-keygen -q -t rsa -b 3072 -N '' -f "$TEMP/key"
  az network nsg create -g "$GROUP" -n gymgang -l "$REGION" -o none
  az network nsg rule create -g "$GROUP" --nsg-name gymgang -n web --priority 100 --protocol Tcp --destination-port-ranges 80 443 --access Allow -o none
  az vm create -g "$GROUP" -n gymgang -l "$REGION" --image Ubuntu2404 --size "$SIZE" --admin-username gymgang --ssh-key-values "$TEMP/key.pub" --assign-identity '[system]' \
    --nsg gymgang --public-ip-sku Standard --public-ip-address-dns-name "$NAME" --os-disk-size-gb "${DISK_GB:-64}" --storage-sku "${DISK_SKU:-Premium_LRS}" \
    --os-disk-delete-option Delete --nic-delete-option Delete -o none
}
# 两边互不依赖，一起做
storage & STORAGE=$!
machine
wait "$STORAGE"
# 服务器用自己的身份写备份，机器上不存密码
az role assignment create --assignee-object-id "$(az vm show -g "$GROUP" -n gymgang --query identity.principalId -o tsv)" --assignee-principal-type ServicePrincipal \
  --role "Storage Blob Data Contributor" --scope "$(az storage account show -g "$GROUP" -n "$STORE" --query id -o tsv)" -o none

SCRIPT=$TEMP/setup.sh
{ echo '#!/bin/bash'; printf '%s=%q\n' DOMAIN "$DOMAIN" GOOGLE "$GOOGLE" CONTACT "$CONTACT" APPLE "$APPLE" STORE "$STORE"; cat setup.sh; } > "$SCRIPT"
OUTPUT=$(az vm run-command invoke -g "$GROUP" -n gymgang --command-id RunShellScript --scripts "@$SCRIPT" --query 'value[0].message' -o tsv)
tail -25 <<< "$OUTPUT"
# 脚本在服务器上出错时，az 仍然算成功
grep -q '^安装完成$' <<< "$OUTPUT" || { echo "服务器上的安装没有完成，看上面的输出"; exit 1; }
for _ in $(seq 30); do curl -fsS "https://$DOMAIN/healthz" && echo " https://$DOMAIN" && exit 0; sleep 4; done
echo "服务器装好了，但 https://$DOMAIN 还打不开"; exit 1
