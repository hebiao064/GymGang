#!/bin/bash
# 在自己的电脑上处理举报，不用登录服务器。先 az login，每次大约半分钟。
# 用法：moderate.sh 名称 [命令] [编号]。名称和 azure.sh 用的一样，命令见 src/moderate.ts，不写就是列出举报
set -euo pipefail
NAME=$1; shift
[ $# -gt 0 ] || set -- list
SITE=https://$NAME.${REGION:-westus2}.cloudapp.azure.com
# 转成 base64 再传，里面有空格和引号也不会被当成命令
ARGS=$(printf '%s\0' "$@" | base64 | tr -d '\n')
az vm run-command invoke -g "${GROUP:-gymgang}" -n gymgang --command-id RunShellScript --query 'value[0].message' -o tsv \
  --scripts "cd /opt/gymgang/Server && echo $ARGS | base64 -d | runuser -u gymgang -- env DATA_DIR=/var/lib/gymgang SITE=$SITE xargs -0 node src/moderate.ts"
