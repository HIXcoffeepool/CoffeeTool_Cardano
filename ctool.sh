#!/usr/bin/env bash
# =============================================================================
#  CoffeeTool (ctool) — Cardano SPO 運用ツール
#  Copyright (c) 2026 CoffeePool
#  License: MIT
#  Version: 1.7.4
#  cardano-cli 11.2.3.0 対応（cardano-node 11.1.3）
# =============================================================================

set -uo pipefail

# --- バージョン ---------------------------------------------------------------
TOOL_VERSION="1.7.4"

# --- 言語設定 (i18n) ----------------------------------------------------------
# 表示言語 ja|en。env の CTOOL_LANG で既定を指定、メニュー [L] で実行中に切替。
# env より前に定義して初期エラーメッセージも切替対象にする。
CTOOL_LANG="${CTOOL_LANG:-ja}"
# t "日本語" "English" : 現在の言語に応じて文字列を返す
t() { [[ "$CTOOL_LANG" == "en" ]] && printf '%s' "$2" || printf '%s' "$1"; }

# --- env ファイルの読み込み ---------------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "$0")"; pwd)"
ENV_FILE="${SCRIPT_DIR}/env"
if [[ -f "$ENV_FILE" ]]; then
  # guild env は $1 参照・set -o posix 設定など副作用があるため
  # source 前後でシェルオプションを完全に保存・復元する
  _saved_opts=$(set +o 2>/dev/null)
  set +u
  # shellcheck source=./env
  source "$ENV_FILE"
  _env_rc=$?
  eval "${_saved_opts}" 2>/dev/null  # source 前の状態に戻す
  set -uo pipefail                   # ctool 必須オプションを再設定
  if [[ $_env_rc -eq 2 ]]; then
    echo -e "\e[31m❌ $(t "cardano-node が起動していないか、ソケットファイルが存在しません。" "cardano-node is not running, or the socket file is missing.")\e[0m"
    echo -e "   $(t "ノードを起動してから ctool を実行してください。" "Start the node before running ctool.")"
    exit 1
  elif [[ $_env_rc -ne 0 ]]; then
    echo -e "\e[31m❌ $(t "env ファイルの読み込みに失敗しました（rc=${_env_rc}）。" "Failed to load the env file (rc=${_env_rc}).")\e[0m"
    exit 1
  fi
else
  echo -e "\e[31m❌ $(t "env ファイルが見つかりません" "env file not found"): ${ENV_FILE}\e[0m"
  echo -e "   $(t "env.sample をコピーして env を作成してください。" "Copy env.sample to env and edit it.")"
  exit 1
fi

# --- 定数（env 派生）---------------------------------------------------------
# guild-operators env は CNODE_HOME / NETWORK_IDENTIFIER を使う
NODE_HOME="${NODE_HOME:-${CNODE_HOME:-}}"
GOVERNANCE_DIR="${NODE_HOME}"   # governance サブディレクトリは使わず NODE_HOME 直下に統一
COLDKEYS_DIR="${COLDKEYS_DIR:-${HOME}/cold-keys}"
NETWORK="${NETWORK:-${NETWORK_IDENTIFIER:---mainnet}}"

# --- カラー定義 ---------------------------------------------------------------
NC='\e[0m'
FG_YELLOW='\e[33m'
FG_BRIGHT_YELLOW='\e[1;37m'
FG_GREEN='\e[32m'
FG_RED='\e[31m'
FG_CYAN='\e[36m'
FG_GRAY='\e[90m'
FG_WHITE='\e[97m'
FG_ORANGE='\e[33m'

# --- 前提チェック -------------------------------------------------------------
if [[ -z "${NODE_HOME:-}" ]]; then
  echo -e "\e[31m❌ $(t "NODE_HOME が設定されていません。env ファイルを確認してください。" "NODE_HOME is not set. Check your env file.")\e[0m"
  exit 1
fi

# =============================================================================
#  UI コンポーネント
# =============================================================================

SEP="  ──────────────────────────────────────────────────"

# --- ウェルカム画面 -----------------------------------------------------------
show_welcome() {
  clear
  echo
  echo -e "     \e[37m▓  ░  ▓  ░  ▓\e[0m"
  echo -e "      \e[37m░▓░  ░▓░  ░\e[0m"
  echo -e "   \e[33m▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄\e[0m"
  echo -e "   \e[33m█\e[1;33m▓▓▓▓▓▓▓▓▓▓▓▓▓\e[0;33m█\e[0m"
  echo -e "   \e[33m█             █▄▄\e[0m"
  echo -e "   \e[33m█             █  █\e[0m"
  echo -e "   \e[33m█             █▀▀\e[0m"
  echo -e "   \e[33m▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀\e[0m"
  echo -e "     \e[33m▀▀▀▀▀▀▀▀▀▀▀\e[0m"
  echo
  echo -e "   \e[33mWelcome to CoffeeTool ☕️\e[0m  \e[90mv${TOOL_VERSION}\e[0m"
  echo
}

# --- ノード情報ヘッダー -------------------------------------------------------
show_header() {
  local node_ver era cli_ver db_size disk_free

  node_ver=$(cardano-node --version 2>/dev/null | head -1 | awk '{print $2}' || echo "N/A")
  cli_ver=$(cardano-cli --version 2>/dev/null | head -1 | awk '{print $2}' || echo "N/A")
  era=$(cardano-cli latest query tip ${NETWORK} 2>/dev/null | jq -r '.era // "N/A"' || echo "N/A")
  db_size=$(du -sh "${NODE_HOME}/db" 2>/dev/null | awk '{print $1}' || echo "N/A")
  disk_free=$(df -h "${NODE_HOME}" 2>/dev/null | tail -1 | awk '{print $4}' || echo "N/A")

  echo -e "  ${FG_YELLOW}$(t "サーバー" "Server ") : BP  │  $(t "ネットワーク" "Network") : mainnet${NC}"
  echo -e "  ${FG_YELLOW}Era      : ${era}  │  $(t "ノード" "Node") : ${node_ver}${NC}"
  echo -e "  ${FG_YELLOW}CLI      : ${cli_ver}  │  DB : ${db_size}  │  $(t "空き" "Free") : ${disk_free}${NC}"
  echo -e "${SEP}"
}

# --- セクション見出し ---------------------------------------------------------
section() {
  echo
  echo -e "  ${FG_YELLOW}$1${NC}"
  echo -e "${SEP}"
  echo
}

# --- 情報ブロック（タイトル + 行）--------------------------------------------
infoblock() {
  local title="$1"; shift
  echo -e "  ${FG_CYAN}── ${title}${NC}"
  for line in "$@"; do
    echo -e "  ${line}"
  done
  echo -e "${SEP}"
}

# --- コピペ用ブロック ---------------------------------------------------------
copyblock() {
  local title="$1"; shift
  echo
  echo -e "  ${FG_CYAN}── ${title}${NC}"
  for line in "$@"; do
    printf "  \033[97m%s\033[0m\n" "${line}"
  done
  echo -e "${SEP}"
  echo
}

# --- tx.raw 表示 --------------------------------------------------------------
show_txraw() {
  local rel="${1:-tx.raw}"
  local txraw_file="${NODE_HOME}/${rel}"
  local base="${rel##*/}"   # エアギャップへは bare なファイル名で渡す
  [[ ! -f "$txraw_file" ]] && { err "$(t "${rel} が見つかりません" "${rel} not found")"; return 1; }
  echo
  echo -e "  ${FG_CYAN}── $(t "${base} をエアギャップに貼り付け（下記を丸ごとコピー）" "Paste ${base} on the air-gap (copy the whole block below)")${NC}"
  echo -e "${SEP}"
  # ヒアドキュメント形式。終端 EOF は行頭でないと終了しないため字下げしない。
  echo "cat > ${base} << EOF"
  cat "$txraw_file"
  echo
  echo "EOF"
  echo -e "${SEP}"
  echo
}

# --- エアギャップ署名済みファイルを貼り付けで取り込む -------------------------
paste_signed_file() {
  local dest="$1"
  local name; name=$(basename "$dest")
  mkdir -p "$(dirname "$dest")"
  echo
  echo -e "  ${FG_CYAN}── $(t "${name} の中身を貼り付けてください" "Paste the contents of ${name}")${NC}"
  info "$(t "エアギャップで出力された ${name}（JSON）をそのまま貼り付け、" "Paste the ${name} (JSON) produced on the air-gap as-is,")"
  info "$(t "最後に改行してから Ctrl-D を押すと取り込みます。" "then add a newline and press Ctrl-D to import.")"
  echo -e "${SEP}"
  local tmp="${dest}.paste.tmp"
  cat > "$tmp"
  echo
  if ! jq -e '(.cborHex // "") | length > 0' "$tmp" >/dev/null 2>&1; then
    err "$(t "有効な TextEnvelope ではありません（cborHex が見つかりません）。貼り付け内容を確認してください。" "Not a valid TextEnvelope (cborHex not found). Check what you pasted.")"
    rm -f "$tmp"
    return 1
  fi
  mv "$tmp" "$dest"
  ok "$(t "${name} を取り込みました" "${name} imported")"
  return 0
}

# --- エアギャップ署名 CLI 表示（payment.skey のみ）---------------------------
show_airgap_sign_payment() {
  local txfile="${1:-tx.raw}"
  local outfile="${2:-tx.signed}"
  local tb="${txfile##*/}" ob="${outfile##*/}"   # エアギャップでは bare 名で扱う
  copyblock "$(t "エアギャップで実行（コピペ用）" "Run on the air-gapped machine (copy-paste)")" \
    "$(t "# cold-keys ロック解除" "# unlock cold-keys")" \
    "chmod 400 \$HOME/cold-keys/payment.skey" \
    "" \
    "cardano-cli latest transaction sign \\" \
    "  --tx-body-file ${tb} \\" \
    "  --signing-key-file \$HOME/cold-keys/payment.skey \\" \
    "  --mainnet \\" \
    "  --out-file ${ob}" \
    "" \
    "$(t "# cold-keys 再ロック" "# re-lock cold-keys")" \
    "chmod 000 \$HOME/cold-keys/payment.skey" \
    "" \
    "$(t "# 署名済みファイルを BP 貼り付け用のヒアドキュメント形式で表示" "# print the signed file as a heredoc to paste on the BP")" \
    "{ echo \"cat > ${ob} << EOF\"; cat ${ob}; echo; echo EOF; }"
}

# --- エアギャップ署名 CLI 表示（payment.skey + stake.skey）-------------------
show_airgap_sign_stake() {
  local txfile="${1:-tx.raw}"
  local outfile="${2:-tx.signed}"
  local tb="${txfile##*/}" ob="${outfile##*/}"   # エアギャップでは bare 名で扱う
  copyblock "$(t "エアギャップで実行（コピペ用）" "Run on the air-gapped machine (copy-paste)")" \
    "$(t "# cold-keys ロック解除" "# unlock cold-keys")" \
    "chmod 400 \$HOME/cold-keys/payment.skey" \
    "chmod 400 \$HOME/cold-keys/stake.skey" \
    "" \
    "cardano-cli latest transaction sign \\" \
    "  --tx-body-file ${tb} \\" \
    "  --signing-key-file \$HOME/cold-keys/payment.skey \\" \
    "  --signing-key-file \$HOME/cold-keys/stake.skey \\" \
    "  --mainnet \\" \
    "  --out-file ${ob}" \
    "" \
    "$(t "# cold-keys 再ロック" "# re-lock cold-keys")" \
    "chmod 000 \$HOME/cold-keys/payment.skey" \
    "chmod 000 \$HOME/cold-keys/stake.skey" \
    "" \
    "$(t "# 署名済みファイルを BP 貼り付け用のヒアドキュメント形式で表示" "# print the signed file as a heredoc to paste on the BP")" \
    "{ echo \"cat > ${ob} << EOF\"; cat ${ob}; echo; echo EOF; }"
}

# --- エアギャップ署名 CLI 表示（node.skey + payment.skey）--------------------
show_airgap_sign_node() {
  local txfile="${1:-tx.raw}"
  local outfile="${2:-tx.signed}"
  local tb="${txfile##*/}" ob="${outfile##*/}"   # エアギャップでは bare 名で扱う
  copyblock "$(t "エアギャップで実行（コピペ用）" "Run on the air-gapped machine (copy-paste)")" \
    "$(t "# cold-keys ロック解除" "# unlock cold-keys")" \
    "chmod u+rwx \$HOME/cold-keys" \
    "" \
    "cardano-cli latest transaction sign \\" \
    "  --tx-body-file ${tb} \\" \
    "  --signing-key-file \$HOME/cold-keys/node.skey \\" \
    "  --signing-key-file \$HOME/cold-keys/payment.skey \\" \
    "  --mainnet \\" \
    "  --out-file ${ob}" \
    "" \
    "$(t "# cold-keys 再ロック" "# re-lock cold-keys")" \
    "chmod a-rwx \$HOME/cold-keys" \
    "" \
    "$(t "# 署名済みファイルを BP 貼り付け用のヒアドキュメント形式で表示" "# print the signed file as a heredoc to paste on the BP")" \
    "{ echo \"cat > ${ob} << EOF\"; cat ${ob}; echo; echo EOF; }"
}

# --- エアギャップ署名 CLI 表示（node.skey + payment.skey + stake.skey）-------
# プール登録・更新の証明書は、コールド鍵とオーナー（stake.skey）の署名も必要
show_airgap_sign_pool() {
  local txfile="${1:-tx.raw}"
  local outfile="${2:-tx.signed}"
  local tb="${txfile##*/}" ob="${outfile##*/}"
  copyblock "$(t "エアギャップで実行（コピペ用）" "Run on the air-gapped machine (copy-paste)")" \
    "$(t "# cold-keys ロック解除" "# unlock cold-keys")" \
    "chmod u+rwx \$HOME/cold-keys" \
    "chmod 400 \$HOME/cold-keys/payment.skey \$HOME/cold-keys/stake.skey" \
    "" \
    "cardano-cli latest transaction sign \\" \
    "  --tx-body-file ${tb} \\" \
    "  --signing-key-file \$HOME/cold-keys/payment.skey \\" \
    "  --signing-key-file \$HOME/cold-keys/node.skey \\" \
    "  --signing-key-file \$HOME/cold-keys/stake.skey \\" \
    "  --mainnet \\" \
    "  --out-file ${ob}" \
    "" \
    "$(t "# cold-keys 再ロック" "# re-lock cold-keys")" \
    "chmod 000 \$HOME/cold-keys/payment.skey \$HOME/cold-keys/stake.skey" \
    "chmod a-rwx \$HOME/cold-keys" \
    "" \
    "$(t "# 署名済みファイルを BP 貼り付け用のヒアドキュメント形式で表示" "# print the signed file as a heredoc to paste on the BP")" \
    "{ echo \"cat > ${ob} << EOF\"; cat ${ob}; echo; echo EOF; }"
}

# --- 確認プロンプト（y/N）-----------------------------------------------------
confirm() {
  local msg="${1:-$(t "実行しますか？" "Proceed?")}"
  echo -en "  ${FG_WHITE}${msg} [y/N]:${NC} "
  local ans
  read -r ans
  [[ "${ans,,}" == "y" ]]
}

# --- Enter 待ち ---------------------------------------------------------------
press_enter() {
  local msg="${1:-$(t "確認したら Enter を押してください" "Press Enter to continue")}"
  echo -en "  ${FG_GRAY}${msg}${NC} "
  read -r
}

# --- ステータス表示 -----------------------------------------------------------
ok()   { echo -e "  ${FG_GREEN}✅ $1${NC}"; }
warn() { echo -e "  ${FG_ORANGE}⚠️  $1${NC}"; }
err()  { echo -e "  ${FG_RED}❌ $1${NC}"; }
info() { echo -e "  ${FG_CYAN}   $1${NC}"; }

# --- UTXO・残高取得 -----------------------------------------------------------
get_payment_balance() {
  local addr
  addr=$(cat "${NODE_HOME}/payment.addr" 2>/dev/null || echo "")

  cardano-cli latest query utxo \
    --address "${addr}" \
    ${NETWORK} 2>"${NODE_HOME}/balance.err" \
    > "${NODE_HOME}/balance.out"

  local total_balance=0
  local tx_in=""

  if [[ ! -s "${NODE_HOME}/balance.out" ]]; then
    echo "0"
    return
  fi

  # 出力形式を判定（先頭行が { なら JSON、そうでなければテーブル）
  if head -1 "${NODE_HOME}/balance.out" | grep -q '^{'; then
    # JSON 形式（cardano-cli 新バージョン）
    total_balance=$(jq '[.[].value.lovelace // 0] | add // 0' "${NODE_HOME}/balance.out" 2>/dev/null || echo 0)
    tx_in=$(jq -r 'keys[] | "--tx-in \(.)"' "${NODE_HOME}/balance.out" 2>/dev/null | tr '\n' ' ')
  else
    # テーブル形式
    while read -r utxo; do
      [[ -z "$utxo" ]] && continue
      local in_addr idx utxo_balance
      in_addr=$(awk '{ print $1 }' <<< "${utxo}")
      idx=$(awk '{ print $2 }' <<< "${utxo}")
      utxo_balance=$(awk '{ print $3 }' <<< "${utxo}")
      [[ "$in_addr" == "TxHash" || "$in_addr" == -* ]] && continue
      total_balance=$(( total_balance + utxo_balance ))
      tx_in+=" --tx-in ${in_addr}#${idx}"
    done < "${NODE_HOME}/balance.out"
  fi

  echo "${total_balance} ${tx_in}"
}

get_reward_balance() {
  # 取得できないとき（ノード未同期・stake アドレス未登録など）は空を返す
  local v
  v=$(cardano-cli latest query stake-address-info \
    --address "$(cat "${NODE_HOME}/stake.addr" 2>/dev/null)" \
    ${NETWORK} 2>/dev/null \
    | jq -r '.[0].rewardAccountBalance // empty' 2>/dev/null)
  [[ "$v" =~ ^[0-9]+$ ]] && echo "$v"
}

lovelace_to_ada() { awk "BEGIN { printf \"%.6f\", $1/1000000 }"; }
# ADA（小数 6 桁まで）→ lovelace。不正な入力は rc=1（awk の %d は環境により 2^31 で頭打ちになるため bash で計算）
ada_to_lovelace() {
  local i f
  [[ "$1" =~ ^([0-9]+)(\.([0-9]{1,6}))?$ ]] || return 1
  i="${BASH_REMATCH[1]}"; f="${BASH_REMATCH[3]}"
  f=$(printf '%-6s' "$f"); f="${f// /0}"
  echo $(( 10#$i * 1000000 + 10#$f ))
}
format_ada()      { awk "BEGIN { printf \"%'.3f\", $1/1000000 }"; }

# cardano-cli 11.x: calculate-min-fee が JSON {"fee": N} を返す場合に対応
# FEE_BUFFER: cli 11 の calculate-min-fee は未署名 body ベースのため witness 分を
# 過小評価しがち（実測で約1 witness=~4400 lovelace 不足）。複数witnessのtxも安全に
# 通すよう余裕を持たせる（余剰分は手数料として消費されるだけで害はない）。
FEE_BUFFER=20000

parse_fee() {
  local raw="$1" v
  v=$(echo "$raw" | jq -r '.fee // empty' 2>/dev/null)
  [[ "$v" =~ ^[0-9]+$ ]] || v=$(echo "$raw" | awk '{print $1}')
  [[ "$v" =~ ^[0-9]+$ ]] || return 1   # 見積りに失敗（以前は 0+バッファで進んでいた）
  echo $(( v + FEE_BUFFER ))
}

# tx_in 文字列から --tx-in の実数をカウント
count_tx_ins() {
  local tx_in_str="$1"
  local n
  n=$(echo "$tx_in_str" | grep -o -- '--tx-in' | wc -l | tr -d ' ')
  echo "${n:-1}"
}

get_params() {
  cardano-cli latest query protocol-parameters \
    ${NETWORK} \
    --out-file "${NODE_HOME}/params.json" 2>/dev/null
}

get_ttl() {
  # エアギャップ往復（ビルド→署名→送信）に時間がかかるため TTL を長めに取る。
  # 1 slot ≈ 1秒。7200 slot ≈ 2時間の有効期間。
  local slot
  slot=$(cardano-cli latest query tip ${NETWORK} 2>/dev/null | jq -r '.slot // "0"' 2>/dev/null || echo "0")
  echo $(( ${slot:-0} + 7200 ))
}

get_pool_info() {
  # Koios の pool_info（bech32 の ID が必要。hex しかなければ変換する）
  local pool_id=""
  pool_id=$(_pool_id_bech32 2>/dev/null || echo "")
  if [[ -z "$pool_id" ]]; then
    pool_id=$(cardano-cli latest stake-pool id \
      --cold-verification-key-file "${NODE_HOME}/cold.vkey" \
      --output-format bech32 2>/dev/null || echo "")
  fi
  [[ -z "$pool_id" ]] && { echo ""; return; }

  curl -s "https://api.koios.rest/api/v1/pool_info" \
    -H "Content-Type: application/json" \
    -d "{\"_pool_bech32_ids\":[\"${pool_id}\"]}" 2>/dev/null \
    | jq -r 'if type == "array" then .[0] // empty else empty end' 2>/dev/null || echo ""
}

get_drep_info() {
  curl -s "https://api.koios.rest/api/v1/drep_info" \
    -H "Content-Type: application/json" \
    -d "{\"_drep_ids\":[\"$1\"]}" 2>/dev/null \
    | jq -r '.[0] // empty'
}

resolve_handle() {
  local handle="${1#\$}"
  curl -s "https://api.handle.me/${handle}" 2>/dev/null \
    | jq -r '.resolved_addresses.ada // empty'
}

# =============================================================================
#  共通部品（v1.7.4）
# =============================================================================

# --- bech32 <-> hex（プール ID・委任先の照合用。python3 を使う）--------------
# _b32 dec <bech32|hex>   → hex（bech32 はチェックサムも検証。不正なら rc=1）
# _b32 enc <hrp> <hex>    → bech32
_b32() {
  python3 -I - "$@" 2>/dev/null << 'PY'
import sys
C = "qpzry9x8gf2tvdw0s3jn54khce6mua7l"
def cb(data, f, t, pad):
    acc = bits = 0; out = []
    for v in data:
        acc = (acc << f) | v; bits += f
        while bits >= t:
            bits -= t; out.append((acc >> bits) & ((1 << t) - 1))
    if pad and bits: out.append((acc << (t - bits)) & ((1 << t) - 1))
    return out
def pm(v):
    G = [0x3b6a57b2, 0x26508e6d, 0x1ea119fa, 0x3d4233dd, 0x2a1462b3]; c = 1
    for x in v:
        b = c >> 25; c = ((c & 0x1ffffff) << 5) ^ x
        for i in range(5):
            if (b >> i) & 1: c ^= G[i]
    return c
def hx(h): return [ord(x) >> 5 for x in h] + [0] + [ord(x) & 31 for x in h]
a = sys.argv[1:]
if a[0] == "dec":
    s = a[1].strip().lower()
    if s and all(c in "0123456789abcdef" for c in s):
        print(s); sys.exit()
    p = s.rfind("1")
    if p < 1: sys.exit(1)
    d = [C.find(c) for c in s[p + 1:]]
    if -1 in d or len(d) < 6 or pm(hx(s[:p]) + d) != 1: sys.exit(1)
    print(bytes(cb(d[:-6], 5, 8, False)).hex())
else:
    hrp = a[1]; d = cb(bytes.fromhex(a[2].strip()), 8, 5, True)
    k = pm(hx(hrp) + d + [0] * 6) ^ 1
    print(hrp + "1" + "".join(C[x] for x in d + [(k >> 5 * (5 - i)) & 31 for i in range(6)]))
PY
}

# --- プール ID（pool.id / pool.id-bech32 のどちらの形式でも可）---------------
_pool_id_hex() {
  local f raw="" h
  for f in pool.id pool.id-bech32; do
    [[ -f "${NODE_HOME}/${f}" ]] || continue
    raw=$(tr -d '[:space:]' < "${NODE_HOME}/${f}")
    [[ -n "$raw" ]] && break
  done
  [[ -z "$raw" ]] && return 1
  h=$(_b32 dec "$raw") || return 1
  [[ "$h" =~ ^[0-9a-f]{56}$ ]] || return 1
  echo "$h"
}
_pool_id_bech32() { local h; h=$(_pool_id_hex) || return 1; _b32 enc pool "$h"; }

# --- ノードから自プールの登録内容を取得（Koios に頼らない）-------------------
_pool_state() {
  local id; id=$(_pool_id_hex) || return 1
  cardano-cli latest query pool-state --stake-pool-id "$id" ${NETWORK} 2>/dev/null
}
# 現在有効な登録値（poolParams）から 1 項目を取り出す。cli の版でキー名が違うため 2 つ試す
_pool_state_get() {   # stdin=pool-state の JSON, $1/$2=キー名（例: spsVrf vrf）
  jq -r --arg a "$1" --arg b "$2" \
    '[.[]? | (.poolParams // .) | objects | (.[$a] // .[$b]) | select(. != null)] | first // empty' 2>/dev/null
}

# --- 誓約額（lovelace）。ノード → Koios の順。取れなければ空 ------------------
_current_pledge() {
  local p
  p=$(_pool_state | _pool_state_get spsPledge pledge)
  [[ "$p" =~ ^[0-9]+$ ]] || p=$(get_pool_info | jq -r '.pledge // empty' 2>/dev/null)
  [[ "$p" =~ ^[0-9]+$ ]] && echo "$p"
}

# --- 送金先アドレスの検証（mainnet の addr1…・bech32 のチェックサムまで確認）--
valid_addr() {
  [[ "$1" =~ ^addr1[02-9ac-hj-np-z]{50,}$ ]] || return 1
  _b32 dec "$1" >/dev/null
}

# --- 新しい tx を始める前に、前回の tx ファイルを消す ------------------------
reset_tx_files() {
  rm -f "${NODE_HOME}/tx.raw" "${NODE_HOME}/tx.signed" "${NODE_HOME}/tx.draft"
}

# --- tx.raw を作る。失敗したらエラーを表示して 1 を返す ----------------------
# 古い tx.raw を先に消すので、作成に失敗したときに前回の tx が表示・署名されることはない。
build_tx_raw() {
  local out="${NODE_HOME}/tx.raw" e
  rm -f "$out"
  e=$(cardano-cli latest transaction build-raw "$@" --out-file "$out" 2>&1)
  if [[ ! -s "$out" ]]; then
    err "$(t "tx.raw の作成に失敗しました。" "Failed to build tx.raw.")"
    [[ -n "$e" ]] && echo -e "  ${FG_GRAY}${e}${NC}"
    return 1
  fi
}

# --- 手数料の見積り（draft を作って calculate-min-fee）。失敗なら rc=1 --------
# $1=witness 数, $2=出力数, 以降=build-raw に渡す引数（--out-file は不要）
estimate_fee() {
  local wit="$1" outs="$2"; shift 2
  local draft="${NODE_HOME}/tx.draft" raw n
  rm -f "$draft"
  cardano-cli latest transaction build-raw "$@" \
    --invalid-hereafter 0 --fee 0 --out-file "$draft" 2>/dev/null || return 1
  n=$(count_tx_ins "$*")
  raw=$(cardano-cli latest transaction calculate-min-fee \
    --tx-body-file "$draft" \
    --protocol-params-file "${NODE_HOME}/params.json" \
    --tx-in-count "$n" --tx-out-count "$outs" --witness-count "$wit" 2>/dev/null) || return 1
  parse_fee "$raw"
}

# =============================================================================
#  メニュー選択（カーソル + 数字入力対応）
# =============================================================================

_draw_menu() {
  local title="$1"
  local selected="$2"
  shift 2
  local items=("$@")

  echo
  echo -e "  ${FG_YELLOW}${title}${NC}"
  echo -e "${SEP}"
  for i in "${!items[@]}"; do
    if [[ $i -eq $selected ]]; then
      echo -e "  ${FG_BRIGHT_YELLOW}▶ ${items[$i]}${NC}"
    else
      echo -e "  ${FG_GRAY}  ${items[$i]}${NC}"
    fi
  done
  echo -e "${SEP}"
  echo -e "  ${FG_GRAY}$(t "↑↓ 移動  Enter 確定  数字キー即選択  q 戻る" "↑↓ move  Enter select  number = quick pick  q back")${NC}"
}

menu_select() {
  local title="$1"; shift
  local items=("$@")
  local total=${#items[@]}
  local selected=0

  tput civis 2>/dev/null || true
  tput sc   2>/dev/null || true  # カーソル位置を保存

  _draw_menu "$title" "$selected" "${items[@]}"

  while true; do
    local key seq
    IFS= read -rs -n1 key

    if [[ $key == $'\e' ]]; then
      IFS= read -rs -n2 -t 0.1 seq 2>/dev/null || seq=""
      case "$seq" in
        '[A') selected=$(( selected - 1 )); [[ $selected -lt 0 ]] && selected=$(( total - 1 )) ;;
        '[B') selected=$(( selected + 1 )); [[ $selected -ge $total ]] && selected=0 ;;
        *) continue ;;
      esac
    elif [[ $key == $'\n' || $key == '' ]]; then
      tput cnorm 2>/dev/null || true
      echo
      [[ "${items[$selected]}" == \[b\]* || "${items[$selected]}" == \[q\]* ]] && return 99
      return $selected
    elif [[ $key =~ ^[1-9]$ ]]; then
      local num=$(( key - 1 ))
      if [[ $num -lt $total ]]; then
        tput cnorm 2>/dev/null || true
        echo
        [[ "${items[$num]}" == \[b\]* || "${items[$num]}" == \[q\]* ]] && return 99
        return $num
      fi
      continue
    elif [[ $key == 'q' || $key == 'b' ]]; then
      tput cnorm 2>/dev/null || true
      echo
      return 99
    else
      continue
    fi

    # 保存したカーソル位置に戻って再描画（行数に依存しないため折り返しに強い）
    tput rc 2>/dev/null || true
    _draw_menu "$title" "$selected" "${items[@]}"
  done
}

# =============================================================================
#  トランザクション共通処理
# =============================================================================

tx_submit() {
  local rel="${1:-tx.signed}"
  local signed_file="${NODE_HOME}/${rel}"
  local name; name=$(basename "$signed_file")

  echo
  info "$(t "エアギャップ出力の「cat > ${rel} << EOF … EOF」を BP の ${NODE_HOME} で実行すると作成できます。" \
           "Run the air-gap output ('cat > ${rel} << EOF … EOF') in ${NODE_HOME} on the BP to create it.")"
  if confirm "$(t "代わりに ctool に直接貼り付けて取り込みますか？（heredocで作成済みなら No）" \
                  "Paste the file content directly into ctool instead? (No if you already created it via heredoc)")"; then
    paste_signed_file "$signed_file" || { press_enter; return 1; }
  else
    press_enter "$(t "${name} を ${signed_file%/*}/ に用意したら Enter を押してください" \
                     "Place ${name} in ${signed_file%/*}/ then press Enter")"
  fi

  if [[ ! -f "$signed_file" ]]; then
    err "$(t "${name} が見つかりません" "${name} not found"): ${signed_file}"
    return 1
  fi

  # 送信前検証(1): 本当に署名済みか。未署名の tx.raw を誤って貼り付けると
  # cborHex は持つため素通りし、submit で MissingVKeyWitness になる。
  local env_type
  env_type=$(jq -r '.type // ""' "$signed_file" 2>/dev/null)
  if [[ "$env_type" == *Unwitnessed* || "$env_type" == *TxBody* ]]; then
    err "$(t "このファイルは未署名です（type: ${env_type}）。" "This file is unsigned (type: ${env_type}).")"
    warn "$(t "未署名の tx.raw を貼り付けた可能性があります。" "You may have pasted the unsigned tx.raw.")"
    info "$(t "エアギャップで署名したファイル（type が「Witnessed Tx …」）を貼り付けてください。" \
             "Paste the air-gap signed file (type 'Witnessed Tx …').")"
    return 1
  fi

  # 送信前検証(2): 署名済みtxが参照する入力が現在のライブUTxOに存在するか確認する。
  # 存在しなければ「古い *-tx.raw に署名した」可能性が高く、submit すると必ず失敗する。
  local tx_inputs stale=""
  tx_inputs=$(cardano-cli debug transaction view --tx-file "$signed_file" 2>/dev/null \
    | jq -r '.inputs[]?' 2>/dev/null)
  if [[ -n "$tx_inputs" ]]; then
    local inp chk
    while IFS= read -r inp; do
      [[ -z "$inp" ]] && continue
      chk=$(cardano-cli latest query utxo --tx-in "$inp" ${NETWORK} 2>/dev/null)
      # 出力に txhash が含まれなければ使用済み（テーブル/JSON どちらの形式でも判定可）
      printf '%s' "$chk" | grep -q "${inp%%#*}" || stale+="${inp} "
    done <<< "$tx_inputs"
  fi
  if [[ -n "$stale" ]]; then
    err "$(t "署名済み tx が参照する入力が現在の UTxO に存在しません:" \
             "The signed tx references inputs that no longer exist in the current UTxO set:")"
    echo -e "  ${FG_GRAY}${stale}${NC}"
    warn "$(t "古い tx.raw に署名している可能性が高いです（送信しても必ず失敗します）。" \
             "You likely signed an old tx.raw (submitting it will always fail).")"
    info "$(t "エアギャップ上の古い tx.raw を削除し、BP で今ビルドした最新の raw を転送して署名し直してください。" \
             "Delete the old tx.raw on the air-gap, transfer the freshly built raw from the BP, and re-sign.")"
    return 1
  fi

  info "$(t "送信中..." "Submitting...")"
  local submit_err
  if submit_err=$(cardano-cli latest transaction submit \
    --tx-file "$signed_file" \
    ${NETWORK} 2>&1); then
    ok "$(t "トランザクションを送信しました" "Transaction submitted")"
    local txid
    txid=$(cardano-cli latest transaction txid --tx-file "$signed_file" 2>/dev/null)
    if [[ -n "$txid" ]]; then
      echo -e "  ${FG_GRAY}Tx ID: ${txid}${NC}"
      info "$(t "反映まで数十秒〜1分ほどかかります。エクスプローラで上記 Tx ID を確認できます。" \
               "It takes ~30-60s to appear on-chain. Look up the Tx ID above in an explorer.")"
    fi
  else
    err "$(t "送信に失敗しました" "Submission failed")"
    [[ -n "$submit_err" ]] && echo -e "  ${FG_GRAY}${submit_err}${NC}"
    # 入力が既に使用済み。「既に取り込み済み」か「別txが入力を消費」かはノードでは区別不可。
    if printf '%s' "$submit_err" | grep -qiE "already been included|All inputs are spent"; then
      warn "$(t "入力UTxOが既に使用済みです（このtxが取り込まれた／別txが入力を消費した、のどちらか）。" \
               "The input UTxO is already spent (either this tx was included, or another tx spent it).")"
      info "$(t "gov-state 等で結果を確認してください。未反映なら、メニューから操作をやり直すと最新のUTxOで再ビルドされます（同じ署名ファイルの再送信では直りません）。" \
               "Check the result (e.g. gov-state). If not reflected, redo the operation from the menu to rebuild with the current UTxO (resubmitting the same signed file will not help).")"
    fi
    return 1
  fi
}

# =============================================================================
#  [1] プール資金の管理
# =============================================================================

menu_wallet() {
  while true; do
    clear
    show_header
    menu_select "$(t "プール資金の管理" "Manage pool funds")" \
      "[1]  $(t "ウォレット残高を表示する" "Show wallet balance")" \
      "[2]  $(t "リワードを送金する"       "Withdraw rewards")" \
      "[3]  $(t "プール資金を送金する"     "Send pool funds")" \
      "[b]  $(t "戻る" "Back")"
    local choice=$?

    case $choice in
      0) wallet_show_balance ;;
      1) wallet_send_reward ;;
      2) wallet_send_payment ;;
      99) return ;;
    esac
  done
}

wallet_show_balance() {
  clear
  section "$(t "ウォレット残高" "Wallet balance")"

  # ファイル存在チェック
  if [[ ! -f "${NODE_HOME}/payment.addr" ]]; then
    err "$(t "payment.addr が見つかりません" "payment.addr not found"): ${NODE_HOME}/payment.addr"
    press_enter; return
  fi
  if [[ ! -f "${NODE_HOME}/stake.addr" ]]; then
    err "$(t "stake.addr が見つかりません" "stake.addr not found"): ${NODE_HOME}/stake.addr"
    press_enter; return
  fi

  info "$(t "残高を取得中..." "Fetching balance...")"

  local result pay_balance utxo_count
  result=$(get_payment_balance)
  pay_balance=$(echo "${result}" | awk '{print $1}')
  if head -1 "${NODE_HOME}/balance.out" 2>/dev/null | grep -q '^{'; then
    utxo_count=$(jq 'length' "${NODE_HOME}/balance.out" 2>/dev/null || echo 0)
  else
    utxo_count=$(awk '/^[a-f0-9]/{n++} END{print n+0}' "${NODE_HOME}/balance.out" 2>/dev/null || echo 0)
  fi

  # クエリエラーの検知
  if [[ -s "${NODE_HOME}/balance.err" ]]; then
    warn "$(t "UTxO クエリでエラーが発生しました：" "The UTxO query returned an error:")"
    while IFS= read -r line; do info "  ${line}"; done < "${NODE_HOME}/balance.err"
    echo
  fi

  local reward_balance pledge_lovelace
  reward_balance=$(get_reward_balance)
  pledge_lovelace=$(_current_pledge)

  echo -e "  ${FG_CYAN}payment.addr${NC}"
  echo -e "    $(t "アドレス" "Address") : $(cat "${NODE_HOME}/payment.addr")"
  echo -e "    $(t "残高    " "Balance") : $(format_ada ${pay_balance:-0}) ADA"
  echo -e "    UTXO     : ${utxo_count}$(t " 件" "")"
  echo
  echo -e "  ${FG_CYAN}$(t "stake.addr（報酬）" "stake.addr (rewards)")${NC}"
  if [[ -n "$reward_balance" ]]; then
    echo -e "    $(t "残高" "Balance") : $(format_ada $reward_balance) ADA"
  else
    echo -e "    $(t "残高" "Balance") : ${FG_RED}$(t "取得できません（ノード未同期、または stake アドレス未登録）" "unavailable (node not synced, or stake address not registered)")${NC}"
  fi
  echo
  if [[ -n "$pledge_lovelace" ]]; then
    [[ $pledge_lovelace -gt 0 ]] && warn "$(t "誓約額 $(format_ada $pledge_lovelace) ADA を維持してください" "Keep at least the pledge of $(format_ada $pledge_lovelace) ADA")"
  else
    warn "$(t "誓約額を取得できませんでした（ノード・Koios とも）" "Could not get the pledge (neither node nor Koios)")"
  fi

  press_enter
}

wallet_send_reward() {
  clear
  section "$(t "リワードを送金する" "Withdraw rewards")"

  local reward_balance
  reward_balance=$(get_reward_balance)

  if [[ -z "$reward_balance" ]]; then
    err "$(t "報酬残高を取得できません（ノード未同期、または stake アドレス未登録）" "Cannot get the reward balance (node not synced, or stake address not registered)")"
    press_enter; return
  fi
  if [[ $reward_balance -eq 0 ]]; then
    warn "$(t "引き出せる報酬がありません" "No rewards available to withdraw")"
    press_enter
    return
  fi

  echo -e "  $(t "stake.addr 残高" "stake.addr balance") : $(format_ada $reward_balance) ADA"
  warn "$(t "報酬は全額のみ引き出し可能です" "Rewards can only be withdrawn in full")"
  echo

  menu_select "$(t "送金先を選択" "Choose destination")" \
    "[1]  $(t "外部アドレス / ADAhandle に送金する" "Send to an external address / ADAhandle")" \
    "[2]  $(t "プールウォレットに送金する（payment.addr）" "Send to the pool wallet (payment.addr)")" \
    "[b]  $(t "戻る" "Back")"
  local choice=$?

  local dest_addr="" dest_label=""

  case $choice in
    0)
      echo -en "  ${FG_WHITE}$(t "送金先（addr1... または \$handle）" "Destination (addr1... or \$handle)")：${NC} "
      local dest_input
      read -r dest_input
      [[ -z "$dest_input" || "$dest_input" == "b" || "$dest_input" == "q" ]] && return
      if [[ "${dest_input}" == \$* ]]; then
        info "$(t "ADAhandle を解決中..." "Resolving ADAhandle...")"
        dest_addr=$(resolve_handle "$dest_input")
        if [[ -z "$dest_addr" ]]; then
          err "$(t "ADAhandle が見つかりませんでした" "ADAhandle not found"): ${dest_input}"
          press_enter; return
        fi
        dest_label="${dest_input}"
      else
        dest_addr="$dest_input"
        dest_label="$(t "外部アドレス" "external address")"
      fi
      if ! valid_addr "$dest_addr"; then
        err "$(t "送金先アドレスが不正です（mainnet の addr1… ではない、または誤り）" "Invalid destination (not a mainnet addr1… address, or a typo)"): ${dest_addr}"
        press_enter; return
      fi
      ;;
    1)
      dest_addr=$(cat "${NODE_HOME}/payment.addr")
      dest_label="$(t "payment.addr（プールウォレット）" "payment.addr (pool wallet)")"
      ;;
    99) return ;;
  esac

  reset_tx_files
  info "$(t "tx.raw を作成中です。しばらくお待ちください…" "Building tx.raw, please wait…")"
  info "$(t "（作成後、この tx.raw をエアギャップに貼り付けて署名します）" "(after building, paste this tx.raw on the air-gap and sign it)")"
  get_params || { err "$(t "プロトコルパラメータを取得できません" "Cannot fetch protocol parameters")"; press_enter; return; }
  local result pay_balance tx_in
  result=$(get_payment_balance)
  pay_balance=$(awk '{print $1}' <<< "${result}")
  tx_in=$(awk '{$1=""; print $0}' <<< "${result}")
  if [[ -z "${tx_in// /}" || ! "$pay_balance" =~ ^[0-9]+$ ]]; then
    err "$(t "payment アドレスに利用可能な UTxO がありません（手数料の支払いに 1 つ必要です）。" "No usable UTxO at the payment address (one is needed to pay the fee).")"
    press_enter; return
  fi

  local pay_addr stake_addr
  pay_addr=$(cat "${NODE_HOME}/payment.addr"); stake_addr=$(cat "${NODE_HOME}/stake.addr")

  local fee
  fee=$(estimate_fee 2 2 ${tx_in} \
    --tx-out "${dest_addr}+0" --tx-out "${pay_addr}+0" \
    --withdrawal "${stake_addr}+${reward_balance}") \
    || { err "$(t "手数料を計算できませんでした" "Could not calculate the fee")"; press_enter; return; }

  local receive_amount=$(( reward_balance - fee ))
  if [[ $receive_amount -lt 1000000 ]]; then
    err "$(t "手数料を引くと受取額が 1 ADA 未満になるため送金できません（報酬 $(format_ada $reward_balance) ADA / 手数料 $(format_ada $fee) ADA）。" "After the fee, less than 1 ADA would be received, so this cannot be sent (rewards $(format_ada $reward_balance) ADA / fee $(format_ada $fee) ADA).")"
    press_enter; return
  fi
  local ttl; ttl=$(get_ttl)

  build_tx_raw ${tx_in} \
    --tx-out "${dest_addr}+${receive_amount}" \
    --tx-out "${pay_addr}+${pay_balance}" \
    --withdrawal "${stake_addr}+${reward_balance}" \
    --invalid-hereafter ${ttl} --fee ${fee} || { press_enter; return; }

  echo
  echo -e "  ${FG_CYAN}── $(t "送金内容の確認" "Review transfer")${NC}"
  echo -e "  $(t "送金先" "To    ") : ${dest_label}"
  echo -e "  ${FG_WHITE}${dest_addr}${NC}"
  echo -e "  $(t "報酬額" "Reward") : $(format_ada $reward_balance) ADA"
  echo -e "  $(t "手数料" "Fee   ") : $(format_ada $fee) ADA"
  echo -e "  $(t "受取額" "Net   ") : $(format_ada $receive_amount) ADA"
  echo -e "${SEP}"
  [[ $choice -eq 0 ]] && warn "$(t "送金先アドレスを、最初から最後まで目で確認してください。" "Check the destination address from start to end.")"

  confirm "$(t "実行しますか？" "Proceed?")" || return

  show_txraw
  show_airgap_sign_stake "tx.raw" "tx.signed"
  if tx_submit "tx.signed"; then
    sleep 3
    wallet_show_balance
  else
    press_enter   # 失敗時はエラーを読めるよう Enter で止める
  fi
}

wallet_send_payment() {
  clear
  section "$(t "プール資金を送金する" "Send pool funds")"

  local result pay_balance tx_in
  result=$(get_payment_balance)
  pay_balance=$(awk '{print $1}' <<< "${result}")
  tx_in=$(awk '{$1=""; print $0}' <<< "${result}")
  if [[ -z "${tx_in// /}" || ! "$pay_balance" =~ ^[0-9]+$ || "$pay_balance" -eq 0 ]]; then
    err "$(t "payment アドレスに利用可能な UTxO がありません。" "No usable UTxO at the payment address.")"
    info "$(t "ノードが同期しているか、payment.addr に資金があるか確認してください。" "Check that the node is synced and payment.addr has funds.")"
    press_enter; return
  fi

  local pledge_lovelace pledge_known=true
  pledge_lovelace=$(_current_pledge)
  if [[ -z "$pledge_lovelace" ]]; then
    pledge_known=false; pledge_lovelace=0
  fi

  local est_fee=200000
  local pledge_max=$(( pay_balance - pledge_lovelace - est_fee ))   # 誓約維持で送れる目安
  local abs_max=$(( pay_balance - est_fee ))                        # 物理的な上限（全額送金）

  echo -e "  $(t "残高                " "Balance             ") : $(format_ada $pay_balance) ADA"
  if [[ "$pledge_known" == "true" ]]; then
    echo -e "  $(t "誓約額              " "Pledge              ") : $(format_ada $pledge_lovelace) ADA"
    echo -e "  $(t "誓約維持で送れる目安" "Sendable (keep pledge)") : $(format_ada $pledge_max) ADA"
  else
    echo -e "  $(t "誓約額              " "Pledge              ") : ${FG_RED}$(t "取得できません" "unavailable")${NC}"
    warn "$(t "誓約額を確認できないため、誓約割れの判定ができません。" "The pledge is unknown, so a pledge shortfall cannot be detected.")"
  fi
  echo -e "  $(t "送金可能上限（全額）" "Max sendable (all)  ") : $(format_ada $abs_max) ADA"
  info "$(t "誓約を下回る送金も可能です（プール引退時など）。下回る場合は確認が出ます。" "Sending below the pledge is allowed (e.g. pool retirement); you'll be asked to confirm if it does.")"
  echo

  echo -e "  ${FG_GRAY}  $(t "b: 戻る" "b: back")${NC}"
  local dest_addr
  while true; do
    echo -en "  ${FG_WHITE}$(t "送金先アドレス" "Destination address")：${NC} "
    read -r dest_addr
    [[ -z "$dest_addr" || "$dest_addr" == "b" || "$dest_addr" == "q" ]] && return
    valid_addr "$dest_addr" && break
    echo; err "$(t "送金先アドレスが不正です（mainnet の addr1… ではない、または誤り）" "Invalid destination (not a mainnet addr1… address, or a typo)")"; echo
  done

  local send_lovelace=0 send_all=false send_ada=""
  while true; do
    echo -en "  ${FG_WHITE}$(t "送金額（ADA、全額送金は all）" "Amount (ADA, or 'all' to send everything)")：${NC} "
    read -r send_ada
    [[ -z "$send_ada" || "$send_ada" == "b" || "$send_ada" == "q" ]] && return
    if [[ "$send_ada" == "all" || "$send_ada" == "全額" || "$send_ada" == "max" ]]; then
      send_all=true; break
    fi
    send_lovelace=$(ada_to_lovelace "$send_ada")
    if [[ ! "$send_lovelace" =~ ^[0-9]+$ || $send_lovelace -le 0 ]]; then
      echo; err "$(t "金額の入力が不正です（例: 100 / 12.5）" "Invalid amount (e.g. 100 / 12.5)")"; echo; continue
    fi
    if [[ $send_lovelace -lt 1000000 ]]; then
      echo; err "$(t "1 ADA 未満は送金できません" "Cannot send less than 1 ADA")"; echo; continue
    fi
    if [[ $send_lovelace -gt $abs_max ]]; then
      echo
      err "$(t "残高を超えています（手数料込みで送れません）" "Exceeds balance (cannot cover amount + fee)")"
      echo -e "  $(t "送金可能上限（全額）" "Max sendable (all)"): $(format_ada $abs_max) ADA"
      echo
      continue
    fi
    break
  done

  reset_tx_files
  info "$(t "tx.raw を作成中です。しばらくお待ちください…" "Building tx.raw, please wait…")"
  info "$(t "（作成後、この tx.raw をエアギャップに貼り付けて署名します）" "(after building, paste this tx.raw on the air-gap and sign it)")"
  get_params || { err "$(t "プロトコルパラメータを取得できません" "Cannot fetch protocol parameters")"; press_enter; return; }
  local min_utxo=1000000   # おつりがこれ未満なら全額送金へ切替（0 lovelace 出力は無効なため）
  local fee change=0 ttl
  local pay_addr; pay_addr=$(cat "${NODE_HOME}/payment.addr")
  local fee_err="$(t "手数料を計算できませんでした" "Could not calculate the fee")"

  if [[ "$send_all" == "true" ]]; then
    fee=$(estimate_fee 1 1 ${tx_in} --tx-out "${dest_addr}+0") || { err "$fee_err"; press_enter; return; }
    send_lovelace=$(( pay_balance - fee ))
    change=0
  else
    fee=$(estimate_fee 1 2 ${tx_in} --tx-out "${dest_addr}+0" --tx-out "${pay_addr}+0") || { err "$fee_err"; press_enter; return; }
    change=$(( pay_balance - send_lovelace - fee ))
    if [[ $change -lt 0 ]]; then
      err "$(t "残高不足です（手数料込みで送れません）" "Insufficient balance (cannot cover amount + fee)")"; press_enter; return
    fi
    if [[ $change -lt $min_utxo ]]; then
      warn "$(t "おつりが最小UTxO未満のため、全額送金に切り替えます。" "Change is below the minimum UTxO; switching to full send.")"
      send_all=true
      fee=$(estimate_fee 1 1 ${tx_in} --tx-out "${dest_addr}+0") || { err "$fee_err"; press_enter; return; }
      send_lovelace=$(( pay_balance - fee ))
      change=0
    fi
  fi

  # 誓約チェック：送金後の残高が誓約を下回る場合はブロックせず確認する
  if [[ "$pledge_known" != "true" ]]; then
    echo
    warn "$(t "誓約額を確認できないまま送金します。送金後の残高 $(format_ada $change) ADA が誓約を下回ると、そのエポックの報酬が 0 になります。" "Sending without knowing the pledge. If the remaining $(format_ada $change) ADA is below the pledge, that epoch's rewards become 0.")"
    confirm "$(t "誓約額を自分で確認済みとして続けますか？" "Continue, having checked the pledge yourself?")" || return
  elif [[ $pledge_lovelace -gt 0 && $change -lt $pledge_lovelace ]]; then
    echo
    warn "$(t "送金後の残高 $(format_ada $change) ADA は誓約額 $(format_ada $pledge_lovelace) ADA を下回ります。" "Balance after sending, $(format_ada $change) ADA, is below the pledge of $(format_ada $pledge_lovelace) ADA.")"
    info "$(t "プール引退などで全額を引き出す場合は続行してください。" "Continue if you are withdrawing everything (e.g. retiring the pool).")"
    info "$(t "現役プールで誓約を割ると、そのエポックの報酬が 0 になります。" "For an active pool, falling below pledge makes that epoch's rewards 0.")"
    confirm "$(t "誓約を下回りますが、続けますか？" "This goes below the pledge. Continue?")" || return
  fi

  ttl=$(get_ttl)
  if [[ "$send_all" == "true" ]]; then
    build_tx_raw ${tx_in} \
      --tx-out "${dest_addr}+${send_lovelace}" \
      --invalid-hereafter ${ttl} --fee ${fee} || { press_enter; return; }
  else
    build_tx_raw ${tx_in} \
      --tx-out "${dest_addr}+${send_lovelace}" \
      --tx-out "${pay_addr}+${change}" \
      --invalid-hereafter ${ttl} --fee ${fee} || { press_enter; return; }
  fi

  echo
  echo -e "  ${FG_CYAN}── $(t "送金内容の確認" "Review transfer")${NC}"
  echo -e "  $(t "送金先" "To    ") :"
  echo -e "  ${FG_WHITE}${dest_addr}${NC}"
  echo -e "  $(t "送金額" "Amount") : $(format_ada $send_lovelace) ADA（${send_lovelace} lovelace）"
  echo -e "  $(t "手数料" "Fee   ") : $(format_ada $fee) ADA"
  echo -e "  $(t "おつり" "Change") : $(format_ada $change) ADA"
  [[ "$send_all" == "true" ]] && echo -e "  ${FG_GRAY}$(t "（全額送金：おつり無し）" "(full send: no change)")${NC}"
  echo -e "${SEP}"
  warn "$(t "送金先アドレスを、最初から最後まで目で確認してください。" "Check the destination address from start to end.")"

  confirm "$(t "実行しますか？" "Proceed?")" || return

  show_txraw
  show_airgap_sign_payment "tx.raw" "tx.signed"
  tx_submit "tx.signed"
  press_enter   # 成功・失敗いずれも結果を読めるよう Enter で止める
}

# =============================================================================
#  [2] プール設定の確認
# =============================================================================

menu_pool_check() {
  while true; do
    clear
    show_header
    menu_select "$(t "プール設定の確認" "Pool status")" \
      "[1]  $(t "現在のブロック生成状態" "Block production status")" \
      "[b]  $(t "戻る" "Back")"
    local choice=$?

    case $choice in
      0) pool_health_check ;;
      99) return ;;
    esac
  done
}

pool_health_check() {
  clear
  section "$(t "ブロック生成 ヘルスチェック" "Block production health check")"
  info "$(t "確認中です。しばらくお待ちください…" "Checking, please wait…")"
  echo

  local all_ok=true hint_kes=false

  # ── ノード ────────────────────────────────────────────────
  echo -e "  ${FG_CYAN}$(t "ノード起動状態" "Node status")${NC}"
  local pid
  pid=$(pgrep -x cardano-node 2>/dev/null | head -1 || echo "")
  if [[ -n "$pid" ]]; then
    ok "$(t "cardano-node 起動中" "cardano-node running")（PID: ${pid}）"
    # BP として起動しているか（KES・証明書の指定がなければ forge しない）
    local cmdline
    cmdline=$(tr '\0' ' ' < "/proc/${pid}/cmdline" 2>/dev/null || echo "")
    if [[ -n "$cmdline" ]]; then
      if [[ "$cmdline" == *--shelley-operational-certificate* && "$cmdline" == *--shelley-kes-key* && "$cmdline" == *--shelley-vrf-key* ]]; then
        ok "$(t "BP として起動（KES・VRF・証明書を指定）" "Running as BP (KES, VRF and cert given)")"
      else
        err "$(t "BP として起動していません（--shelley-kes-key / --shelley-vrf-key / --shelley-operational-certificate の指定がない）" "Not running as BP (missing --shelley-kes-key / --shelley-vrf-key / --shelley-operational-certificate)")"
        all_ok=false
      fi
    fi
    # 同期状況
    local sync
    sync=$(cardano-cli latest query tip ${NETWORK} 2>/dev/null | jq -r '.syncProgress // empty' 2>/dev/null)
    if [[ -z "$sync" ]]; then
      err "$(t "ノードが応答しません（起動直後の台帳読み込み中の可能性）" "The node does not answer (it may still be loading the ledger)")"
      all_ok=false
    elif awk "BEGIN { exit !(${sync} >= 99.99) }"; then
      ok "$(t "同期" "Sync") : ${sync} %"
    else
      err "$(t "同期が終わっていません" "Not fully synced") : ${sync} %"
      all_ok=false
    fi
  else
    err "$(t "cardano-node が起動していません" "cardano-node is not running")"
    all_ok=false
  fi
  echo

  # ── 必須ファイル ──────────────────────────────────────────
  echo -e "  ${FG_CYAN}$(t "必須ファイル" "Required files")${NC}"
  local f
  for f in kes.skey kes.vkey vrf.skey vrf.vkey node.cert; do
    if [[ -f "${NODE_HOME}/${f}" ]]; then
      ok "${f}"
    else
      err "${f}  $(t "見つかりません" "not found")"
      all_ok=false
    fi
  done
  echo

  # ── KES ───────────────────────────────────────────────────
  echo -e "  ${FG_CYAN}$(t "KES 証明書の状態" "KES certificate status")${NC}"
  local kes_info
  kes_info=$(cardano-cli latest query kes-period-info \
    --op-cert-file "${NODE_HOME}/node.cert" \
    ${NETWORK} 2>/dev/null \
    | sed -n '/^[[:space:]]*{/,$p' || echo "")

  if [[ -n "$kes_info" ]]; then
    local kes_current kes_expiry kes_start kes_counter state_counter kes_expiry_date slots_per_kes
    kes_current=$(echo "$kes_info"      | jq -r '.qKesCurrentKesPeriod // "0"')
    kes_expiry=$(echo "$kes_info"       | jq -r '.qKesEndKesInterval // "0"')
    kes_start=$(echo "$kes_info"        | jq -r '.qKesStartKesInterval // empty')
    kes_counter=$(echo "$kes_info"      | jq -r '.qKesOnDiskOperationalCertificateNumber // "0"')
    state_counter=$(echo "$kes_info"    | jq -r '.qKesNodeStateOperationalCertificateNumber // empty')
    kes_expiry_date=$(echo "$kes_info"  | jq -r '.qKesKesKeyExpiry // ""')
    slots_per_kes=$(echo "$kes_info"    | jq -r '.qKesSlotsPerKesPeriod // 129600')
    local kes_remaining=$(( ${kes_expiry:-0} - ${kes_current:-0} ))
    local kes_days=$(( kes_remaining * slots_per_kes / 86400 ))

    if [[ $kes_remaining -le 0 ]]; then
      err "$(t "KES 期限切れ（現在期=${kes_current}  期限期=${kes_expiry}）" "KES expired (current=${kes_current}  end=${kes_expiry})")"
      all_ok=false; hint_kes=true
    elif [[ $kes_days -lt 14 ]]; then
      warn "$(t "KES 残日数 : 約${kes_days}日（残り${kes_remaining}期）— 早めに更新してください" "KES days left: ~${kes_days} days (${kes_remaining} periods) — rotate soon")"
      hint_kes=true
    else
      ok "$(t "KES 残日数" "KES days left") : $(t "約${kes_days}日（残り${kes_remaining}期）" "~${kes_days} days (${kes_remaining} periods)")"
    fi
    [[ -n "$kes_expiry_date" ]] && info "$(t "有効期限" "Expiry") : ${kes_expiry_date}"

    # 開始期が未来の証明書は無効
    if [[ "$kes_start" =~ ^[0-9]+$ && "$kes_current" =~ ^[0-9]+$ && $kes_start -gt $kes_current ]]; then
      err "$(t "証明書の開始 KES 期（${kes_start}）が現在の期（${kes_current}）より先です。この証明書は無効です。" "The cert's start KES period (${kes_start}) is after the current period (${kes_current}); the cert is invalid.")"
      all_ok=false; hint_kes=true
    fi

    # 証明書の番号は「チェーン上の値」か「その +1」でないと、作ったブロックが拒否される
    if [[ "$state_counter" =~ ^[0-9]+$ ]] && [[ "$kes_counter" =~ ^[0-9]+$ ]]; then
      if (( kes_counter == state_counter || kes_counter == state_counter + 1 )); then
        ok "$(t "opcert カウンター（証明書｜チェーン）" "opcert counter (cert | chain)") : ${kes_counter} | ${state_counter}"
      else
        err "$(t "opcert カウンターが不整合（証明書=${kes_counter}｜チェーン=${state_counter}）" "opcert counter mismatch (cert=${kes_counter} | chain=${state_counter})")"
        warn "$(t "証明書の番号は ${state_counter} か $(( state_counter + 1 )) である必要があります。このままでは作ったブロックが拒否されます。" "The cert number must be ${state_counter} or $(( state_counter + 1 )). Blocks made now will be rejected.")"
        info "$(t "エアギャップで --counter-value $(( state_counter + 1 )) として node.cert を発行し直してください（KES キーはそのままで可）。" "Re-issue node.cert on the air-gap with --counter-value $(( state_counter + 1 )) (the KES key can stay).")"
        all_ok=false
      fi
    else
      ok "$(t "opcert カウンター（証明書）" "opcert counter (cert)") : ${kes_counter}  $(t "（チェーン上の値なし＝ブロック未生成）" "(no on-chain value = no blocks yet)")"
    fi
  else
    err "$(t "KES 情報を取得できません" "Cannot fetch KES info")"
    all_ok=false
  fi

  # node.cert に入っている KES 公開鍵と kes.vkey が同じか
  # （node.cert の cborHex は 8284 5820 <KES 公開鍵 32 バイト>… で始まる）
  local cert_cbor kes_cbor
  cert_cbor=$(jq -r '.cborHex // empty' "${NODE_HOME}/node.cert" 2>/dev/null)
  kes_cbor=$(jq -r '.cborHex // empty' "${NODE_HOME}/kes.vkey" 2>/dev/null)
  if [[ "$cert_cbor" == 82845820* && "$kes_cbor" == 5820* ]]; then
    if [[ "${cert_cbor:8:64}" == "${kes_cbor:4:64}" ]]; then
      ok "$(t "node.cert と kes.vkey の組み合わせ : 一致" "node.cert matches kes.vkey")"
    else
      err "$(t "node.cert と kes.vkey が一致しません（別の KES キー用の証明書です）" "node.cert does not match kes.vkey (it was issued for another KES key)")"
      all_ok=false; hint_kes=true
    fi
  fi

  # 差し替えたのに再起動していないか（ノード起動後にファイルが更新されている）
  if [[ -n "$pid" ]]; then
    local up now started mt
    up=$(ps -o etimes= -p "$pid" 2>/dev/null | tr -d ' ')
    if [[ "$up" =~ ^[0-9]+$ ]]; then
      now=$(date +%s); started=$(( now - up ))
      for f in node.cert kes.skey; do
        mt=$(stat -c %Y "${NODE_HOME}/${f}" 2>/dev/null || echo 0)
        if [[ "$mt" =~ ^[0-9]+$ && $mt -gt $(( started + 5 )) ]]; then
          err "$(t "${f} がノード起動後に更新されています。再起動するまで新しいファイルは使われません。" "${f} was changed after the node started; it is not used until you restart.")"
          all_ok=false
        fi
      done
    fi
  fi
  echo

  # ── VRF ───────────────────────────────────────────────────
  echo -e "  ${FG_CYAN}$(t "VRF キー照合" "VRF key check")${NC}"
  local pstate kinfo
  pstate=$(_pool_state)
  kinfo=$(get_pool_info)
  # vrf.skey（seed 32 + 公開鍵 32 バイト）の後半と vrf.vkey が同じか
  local vs vk
  vs=$(jq -r '.cborHex // empty' "${NODE_HOME}/vrf.skey" 2>/dev/null)
  vk=$(jq -r '.cborHex // empty' "${NODE_HOME}/vrf.vkey" 2>/dev/null)
  if [[ "$vs" == 5840* && ${#vs} -eq 132 && "$vk" == 5820* ]]; then
    if [[ "${vs:68:64}" == "${vk:4:64}" ]]; then
      ok "$(t "vrf.skey と vrf.vkey : 一致" "vrf.skey matches vrf.vkey")"
    else
      err "$(t "vrf.skey と vrf.vkey が一致しません" "vrf.skey does not match vrf.vkey")"
      all_ok=false
    fi
  fi
  # vrf.vkey とチェーンに登録された VRF が同じか
  local vrf_local vrf_chain vrf_src
  vrf_local=$(cardano-cli latest node key-hash-VRF --verification-key-file "${NODE_HOME}/vrf.vkey" 2>/dev/null | tr -d '[:space:]')
  vrf_chain=$(echo "$pstate" | _pool_state_get spsVrf vrf); vrf_src="node"
  if [[ ! "$vrf_chain" =~ ^[0-9a-f]{64}$ ]]; then
    vrf_chain=$(echo "$kinfo" | jq -r '.vrf_key_hash // empty' 2>/dev/null); vrf_src="Koios"
  fi
  if [[ -z "$vrf_local" || -z "$vrf_chain" ]]; then
    warn "$(t "VRF の登録値を照合できませんでした（pool.id が無い、またはノード・Koios から取得できない）" "Could not compare with the registered VRF (no pool.id, or neither node nor Koios answered)")"
  elif [[ "$vrf_local" == "$vrf_chain" ]]; then
    ok "$(t "vrf.vkey とチェーン上の登録値 : 一致（${vrf_src}）" "vrf.vkey matches the registered value (${vrf_src})")"
  else
    err "$(t "vrf.vkey がチェーンに登録された VRF と違います。このままではリーダーに選ばれません。" "vrf.vkey differs from the registered VRF. The pool will never be elected leader.")"
    all_ok=false
  fi
  echo

  # ── 誓約・委任・引退 ──────────────────────────────────────
  echo -e "  ${FG_CYAN}$(t "誓約・委任" "Pledge and delegation")${NC}"
  local pledge
  pledge=$(echo "$pstate" | _pool_state_get spsPledge pledge)
  [[ "$pledge" =~ ^[0-9]+$ ]] || pledge=$(echo "$kinfo" | jq -r '.pledge // empty' 2>/dev/null)
  local sinfo deleg rew bal
  sinfo=$(cardano-cli latest query stake-address-info --address "$(cat "${NODE_HOME}/stake.addr" 2>/dev/null)" ${NETWORK} 2>/dev/null)
  deleg=$(echo "$sinfo" | jq -r '.[0].stakeDelegation // empty' 2>/dev/null)
  rew=$(echo "$sinfo" | jq -r '.[0].rewardAccountBalance // empty' 2>/dev/null)
  bal=$(get_payment_balance | awk '{print $1}')
  if [[ "$pledge" =~ ^[0-9]+$ && "$bal" =~ ^[0-9]+$ ]]; then
    local owner_stake=$(( bal + ${rew:-0} ))
    if [[ $owner_stake -ge $pledge ]]; then
      ok "$(t "誓約 : 達成（オーナー保有 $(format_ada $owner_stake) / 誓約 $(format_ada $pledge) ADA）" "Pledge met (owner holds $(format_ada $owner_stake) / pledge $(format_ada $pledge) ADA)")"
    else
      err "$(t "誓約を満たしていません（オーナー保有 $(format_ada $owner_stake) / 誓約 $(format_ada $pledge) ADA）。このままではエポックの報酬が 0 になります。" "Pledge not met (owner holds $(format_ada $owner_stake) / pledge $(format_ada $pledge) ADA). Epoch rewards will be 0.")"
      all_ok=false
    fi
  else
    warn "$(t "誓約の達成状況を確認できませんでした" "Could not check whether the pledge is met")"
  fi
  local my_hex deleg_hex
  my_hex=$(_pool_id_hex 2>/dev/null || echo "")
  deleg_hex=$( [[ -n "$deleg" ]] && _b32 dec "$deleg" || echo "")
  if [[ -z "$sinfo" || "$sinfo" == "[]" ]]; then
    warn "$(t "stake.addr の状態を取得できませんでした" "Could not get the stake.addr status")"
  elif [[ -z "$deleg" ]]; then
    err "$(t "stake.addr がどのプールにも委任していません（誓約に数えられません）" "stake.addr is not delegated to any pool (it does not count toward the pledge)")"
    all_ok=false
  elif [[ -n "$my_hex" && -n "$deleg_hex" ]]; then
    if [[ "$deleg_hex" == "$my_hex" ]]; then
      ok "$(t "stake.addr の委任先 : 自分のプール" "stake.addr is delegated to this pool")"
    else
      err "$(t "stake.addr が別のプールに委任しています（誓約に数えられません）: ${deleg}" "stake.addr is delegated to another pool (it does not count toward the pledge): ${deleg}")"
      all_ok=false
    fi
  else
    warn "$(t "stake.addr の委任先を照合できませんでした（委任先: ${deleg}）" "Could not compare the stake.addr delegation (delegated to: ${deleg})")"
  fi
  # 引退の予定
  local retiring
  retiring=$(echo "$pstate" | jq -r '[.[]? | .retiring? // empty] | first // empty' 2>/dev/null)
  [[ -z "$retiring" ]] && retiring=$(echo "$kinfo" | jq -r '.retiring_epoch // empty' 2>/dev/null)
  if [[ -n "$retiring" ]]; then
    err "$(t "このプールは引退が予定されています（エポック ${retiring}）" "This pool is scheduled to retire (epoch ${retiring})")"
    all_ok=false
  fi
  echo

  # ── 総合判定 ──────────────────────────────────────────────
  echo -e "  ${FG_CYAN}$(t "総合判定" "Overall")${NC}"
  if [[ "$all_ok" == "true" ]]; then
    ok "$(t "ブロック生成可能な状態です" "Ready to produce blocks")"
    [[ "$hint_kes" == "true" ]] && warn "$(t "KES の残りが少なくなっています。[3] KES の更新をする を実行してください" "KES is running low. Run [3] Update KES")"
  else
    err "$(t "問題があります。上の ❌ の項目を確認してください" "There are problems. Check the ❌ items above")"
    [[ "$hint_kes" == "true" ]] && warn "$(t "KES の問題は [3] KES の更新をする で直せます" "KES problems can be fixed with [3] Update KES")"
  fi

  press_enter
}

# =============================================================================
#  [3] KES の更新をする
# =============================================================================

menu_kes_update() {
  clear
  section "$(t "KES の更新をする" "Update KES")"

  local kes_info
  kes_info=$(cardano-cli latest query kes-period-info \
    --op-cert-file "${NODE_HOME}/node.cert" \
    ${NETWORK} 2>/dev/null \
    | sed -n '/^{/,$p' || echo "")

  if [[ -z "$kes_info" ]]; then
    err "$(t "KES 情報を取得できません。ノードが起動しているか確認してください。" "Cannot fetch KES info. Check that the node is running.")"
    press_enter; return
  fi

  local kes_current kes_expiry kes_counter kes_expiry_date slots_per_kes
  kes_current=$(echo "$kes_info"     | jq -r '.qKesCurrentKesPeriod // "0"')
  kes_expiry=$(echo "$kes_info"      | jq -r '.qKesEndKesInterval // "0"')
  kes_counter=$(echo "$kes_info"     | jq -r '.qKesOnDiskOperationalCertificateNumber // "0"')
  kes_expiry_date=$(echo "$kes_info" | jq -r ".qKesKesKeyExpiry // \"$(t "不明" "unknown")\"")
  slots_per_kes=$(echo "$kes_info"   | jq -r '.qKesSlotsPerKesPeriod // 129600')

  local kes_remaining=$(( ${kes_expiry:-0} - ${kes_current:-0} ))
  local kes_days=$(( kes_remaining * slots_per_kes / 86400 ))

  if [[ $kes_remaining -le 0 ]]; then
    echo -e "  $(t "KES 残日数 " "KES days left") : ${FG_RED}$(t "期限切れ" "expired")${NC}$(t "（現在期=${kes_current} / 期限期=${kes_expiry}）" " (current=${kes_current} / end=${kes_expiry})")"
  else
    echo -e "  $(t "KES 残日数 " "KES days left") : ${kes_days}$(t " 日（残り${kes_remaining}期）" " days (${kes_remaining} periods)")"
  fi
  echo -e "  $(t "更新回数   " "Counter    ") : ${kes_counter}"
  echo -e "  $(t "有効期限   " "Expiry     ") : ${kes_expiry_date}"
  echo

  confirm "$(t "更新しますか？" "Update now?")" || return

  _kes_check_schedule       || return
  _kes_step1_generate       || { err "$(t "STEP 1 で問題が発生したため中断します。" "STEP 1 failed; aborting.")"; press_enter; return; }
  _kes_step2_transfer       || return
  _kes_step3_transfer_cert  || return
  _kes_step4_restart
}

# genesis ファイルの場所はガイドにより異なる（mainnet-byron-genesis.json / byron-genesis.json）
_genesis_file() {
  local f
  for f in "${NODE_HOME}/${NODE_CONFIG:-mainnet}-$1-genesis.json" "${NODE_HOME}/$1-genesis.json"; do
    [[ -f "$f" ]] && { echo "$f"; return 0; }
  done
  return 1
}

# kes-period-info を JSON だけ取り出して返す（失敗時は空）
_kes_query() {
  cardano-cli latest query kes-period-info \
    --op-cert-file "$1" \
    ${NETWORK} 2>/dev/null \
    | sed -n '/^[[:space:]]*{/,$p' || true
}

_kes_check_schedule() {
  info "$(t "ブロック生成スケジュールを確認中..." "Checking block production schedule...")"

  # cncli.db は guild の構成では guild-db/cncli/ 配下
  local db="" f
  for f in "${NODE_HOME}/guild-db/cncli/cncli.db" "${NODE_HOME}/cncli/cncli.db"; do
    [[ -f "$f" ]] && { db="$f"; break; }
  done
  local byron shelley pool_hex missing=""
  byron=$(_genesis_file byron || true)
  shelley=$(_genesis_file shelley || true)
  pool_hex=$(tr -d '[:space:]' < "${NODE_HOME}/pool.id" 2>/dev/null || true)
  [[ -z "$db" ]]                         && missing+=" cncli.db"
  [[ -z "$byron" || -z "$shelley" ]]     && missing+=" genesis"
  [[ ! "$pool_hex" =~ ^[0-9a-f]{56}$ ]]  && missing+=" pool.id(hex)"
  [[ ! -f "${NODE_HOME}/vrf.skey" ]]     && missing+=" vrf.skey"

  if [[ -n "$missing" ]]; then
    warn "$(t "スケジュールを確認できません（見つからないもの:${missing}）。" "Cannot check the schedule (missing:${missing}).")"
    info "$(t "gLiveView などで次のブロック予定が近くないことを確認してから続けてください。" "Check in gLiveView or similar that no block is due soon before continuing.")"
    confirm "$(t "このまま続けますか？" "Continue anyway?")" || return 1
    return 0
  fi

  info "$(t "cncli leaderlog を実行中（数十秒かかることがあります）..." "Running cncli leaderlog (may take a few dozen seconds)...")"
  local schedule
  schedule=$(cncli leaderlog \
    --db "$db" \
    --byron-genesis "$byron" \
    --shelley-genesis "$shelley" \
    --pool-id "$pool_hex" \
    --pool-vrf-skey "${NODE_HOME}/vrf.skey" \
    --ledger-set current 2>/dev/null || true)

  # 取得失敗を「予定なし」と取り違えないよう、結果の形を確かめる
  if ! echo "$schedule" | jq -e '.assignedSlots | type == "array"' >/dev/null 2>&1; then
    warn "$(t "スケジュールを取得できませんでした（cncli の同期が最新でない可能性があります）。" "Could not get the schedule (cncli may not be fully synced).")"
    info "$(t "gLiveView などで次のブロック予定が近くないことを確認してから続けてください。" "Check in gLiveView or similar that no block is due soon before continuing.")"
    confirm "$(t "このまま続けますか？" "Continue anyway?")" || return 1
    return 0
  fi

  local current_slot
  current_slot=$(cardano-cli latest query tip ${NETWORK} 2>/dev/null | jq -r '.slot // 0' 2>/dev/null || echo 0)
  [[ "$current_slot" =~ ^[0-9]+$ ]] || current_slot=0

  local next_slot
  next_slot=$(echo "$schedule" | jq -r \
    "[.assignedSlots[] | select(.slot > ${current_slot})] | sort_by(.slot) | .[0].slot // 0" \
    2>/dev/null || echo 0)
  [[ "$next_slot" =~ ^[0-9]+$ ]] || next_slot=0

  if [[ "$next_slot" -gt 0 ]]; then
    local diff=$(( next_slot - current_slot ))
    local diff_min=$(( diff / 60 ))
    local diff_hour=$(( diff_min / 60 ))

    if [[ $diff -lt 3600 ]]; then
      warn "$(t "1時間以内にブロック生成があります（${diff_min}分後）" "A block is scheduled within the hour (in ${diff_min} min)")"
      confirm "$(t "それでも実行しますか？" "Proceed anyway?")" || return 1
    else
      ok "$(t "次のブロック生成まで ${diff_hour}時間$(( diff_min % 60 ))分 あります" "Next block is in ${diff_hour}h $(( diff_min % 60 ))m")"
      confirm "$(t "実行しますか？" "Proceed?")" || return 1
    fi
  else
    ok "$(t "現エポック内に、この先のブロック予定はありません" "No more blocks scheduled this epoch")"
    confirm "$(t "実行しますか？" "Proceed?")" || return 1
  fi
  return 0
}

_kes_step1_generate() {
  section "$(t "STEP 1: BP で新しい KES キーを生成" "STEP 1: Generate a new KES key on the BP")"

  local ts
  ts=$(date +%Y%m%d_%H%M%S)
  [[ -f "${NODE_HOME}/kes.vkey" ]]  && cp "${NODE_HOME}/kes.vkey"  "${NODE_HOME}/kes-bk-${ts}.vkey"
  [[ -f "${NODE_HOME}/kes.skey" ]]  && cp "${NODE_HOME}/kes.skey"  "${NODE_HOME}/kes-bk-${ts}.skey"
  [[ -f "${NODE_HOME}/node.cert" ]] && cp "${NODE_HOME}/node.cert" "${NODE_HOME}/node-bk-${ts}.cert"
  ok "$(t "既存ファイルをバックアップしました（${ts}）" "Backed up existing files (${ts})")"

  if ! cardano-cli latest node key-gen-KES \
    --verification-key-file "${NODE_HOME}/kes.vkey" \
    --signing-key-file "${NODE_HOME}/kes.skey"; then
    err "$(t "KES キーの生成に失敗しました。" "Failed to generate KES key.")"
    # 上書きに失敗している可能性があるためバックアップから復元
    [[ -f "${NODE_HOME}/kes-bk-${ts}.vkey" ]] && cp "${NODE_HOME}/kes-bk-${ts}.vkey" "${NODE_HOME}/kes.vkey"
    [[ -f "${NODE_HOME}/kes-bk-${ts}.skey" ]] && cp "${NODE_HOME}/kes-bk-${ts}.skey" "${NODE_HOME}/kes.skey"
    return 1
  fi
  ok "$(t "新規 kes.vkey / kes.skey を生成しました" "Generated new kes.vkey / kes.skey")"

  warn "$(t "この時点で kes.skey は新しくなり、node.cert は旧のままです。" "kes.skey is now new while node.cert is still the old one.")"
  info "$(t "STEP 4 の再起動までに予期せぬノード再起動が起きると forge が一時停止します。" "If the node restarts unexpectedly before STEP 4, forging will pause.")"
  info "$(t "問題時は kes-bk-${ts}.* / node-bk-${ts}.cert から復元できます。" "On trouble, restore from kes-bk-${ts}.* / node-bk-${ts}.cert.")"

  # 新しいカウンター = チェーンが最後に見たカウンター（ノード状態）+ 1。
  # 証明書ファイル側（OnDisk）+1 は、前回の更新後にまだブロックを作っていないと +2 になり拒否される。
  local q="" state_counter="" disk_counter=""
  [[ -f "${NODE_HOME}/node-bk-${ts}.cert" ]] && q=$(_kes_query "${NODE_HOME}/node-bk-${ts}.cert")
  if [[ -n "$q" ]]; then
    state_counter=$(echo "$q" | jq -r '.qKesNodeStateOperationalCertificateNumber // empty' 2>/dev/null || true)
    disk_counter=$(echo "$q"  | jq -r '.qKesOnDiskOperationalCertificateNumber // empty' 2>/dev/null || true)
  fi

  local new_counter=""
  if [[ "$state_counter" =~ ^[0-9]+$ ]]; then
    new_counter=$(( state_counter + 1 ))
  elif [[ -n "$q" ]] && echo "$q" | jq -e 'has("qKesNodeStateOperationalCertificateNumber") and .qKesNodeStateOperationalCertificateNumber == null' >/dev/null 2>&1; then
    # まだ 1 ブロックも生成していないプール（13章と同じく 0 として扱う）
    state_counter="$(t "なし（ブロック未生成）" "none (no blocks yet)")"
    new_counter=1
  else
    err "$(t "オンチェーンの op-cert カウンターを取得できませんでした。" "Could not read the on-chain op-cert counter.")"
    warn "$(t "誤ったカウンターで証明書を発行するとブロック生成が停止します。" "Issuing a cert with the wrong counter will stop block production.")"
    info "$(t "正しい値は「最後にブロックを生成した証明書の番号 + 1」です。" "The correct value is the number of the cert your last block was made with, plus 1.")"
    confirm "$(t "カウンターを手動で確認できる場合のみ続行してください。続けますか？" "Continue only if you can verify the counter manually. Proceed?")" || return 1
    local manual=""
    while [[ ! "$manual" =~ ^[0-9]+$ ]]; do
      printf "  %s: " "$(t "新しいカウンター値（次に発行する証明書番号）を入力" "Enter the new counter value (next cert number)")"
      read -r manual
    done
    new_counter="$manual"
    state_counter="$(t "(手動)" "(manual)")"
  fi

  local slots_per_kes current_slot
  slots_per_kes=$(echo "$q" | jq -r '.qKesSlotsPerKesPeriod // empty' 2>/dev/null || true)
  if [[ ! "$slots_per_kes" =~ ^[0-9]+$ ]]; then
    local sg; sg=$(_genesis_file shelley || true)
    slots_per_kes=$(jq -r '.slotsPerKESPeriod // empty' "$sg" 2>/dev/null || true)
  fi
  [[ "$slots_per_kes" =~ ^[0-9]+$ ]] || slots_per_kes=129600
  current_slot=$(cardano-cli latest query tip ${NETWORK} 2>/dev/null | jq -r '.slot // 0' 2>/dev/null || echo 0)
  if [[ ! "$current_slot" =~ ^[0-9]+$ ]] || [[ "$current_slot" -eq 0 ]]; then
    err "$(t "現在のスロットを取得できませんでした。ノードの同期状態を確認してください。" "Could not get the current slot. Check that the node is synced.")"
    return 1
  fi
  local start_kes=$(( current_slot / slots_per_kes ))

  _KES_TS="$ts"
  _KES_NEW_COUNTER="$new_counter"
  _KES_START="$start_kes"
  _KES_VK_HASH=$(sha256sum "${NODE_HOME}/kes.vkey" | awk '{print $1}')
  _KES_SK_HASH=$(sha256sum "${NODE_HOME}/kes.skey" | awk '{print $1}')

  echo
  echo -e "  $(t "チェーン上のカウンター    " "On-chain counter        ") : ${state_counter}"
  [[ "$disk_counter" =~ ^[0-9]+$ ]] && \
  echo -e "  $(t "今の node.cert の番号     " "Current node.cert number") : ${disk_counter}"
  echo -e "  $(t "新しいカウンター値        " "New counter value       ") : ${FG_GREEN}${new_counter}${NC}"
  echo -e "  startKesPeriod             : ${FG_GREEN}${start_kes}${NC}"
  echo -e "${SEP}"
  info "$(t "この値は STEP 3 のエアギャップ用コマンドに入ります。" "These values go into the air-gap commands in STEP 3.")"
  press_enter
}

_kes_step2_transfer() {
  section "$(t "STEP 2: kes.vkey / kes.skey をエアギャップへ転送" "STEP 2: Transfer kes.vkey / kes.skey to the air-gap")"

  echo -e "  $(t "BP の \${NODE_HOME} から USB に kes.vkey / kes.skey をコピーし、" "Copy kes.vkey / kes.skey from \${NODE_HOME} on the BP to USB,")"
  echo -e "  $(t "エアギャップの \${NODE_HOME} に置いてください。" "and put them in \${NODE_HOME} on the air-gap.")"
  echo -e "  ${FG_GRAY}$(t "（node.cert の発行に使うのは kes.vkey。kes.skey は分散バックアップ）" "(node.cert is issued from kes.vkey; kes.skey is a spare backup)")${NC}"
  copyblock "$(t "エアギャップで実行（ハッシュ確認）" "Run on the air-gapped machine (hash check)")" \
    "sha256sum \${NODE_HOME}/kes.vkey \${NODE_HOME}/kes.skey"
  echo -e "  $(t "BP 側のハッシュ値（一致すれば OK）：" "BP-side hashes (must match):")"
  echo -e "    kes.vkey : ${_KES_VK_HASH}"
  echo -e "    kes.skey : ${_KES_SK_HASH}"
  echo

  press_enter "$(t "転送してハッシュが一致したら Enter を押してください" "Press Enter once transferred and the hashes match")"
}

_kes_step3_transfer_cert() {
  section "$(t "STEP 3: エアギャップで node.cert を発行して BP へ転送" "STEP 3: Issue node.cert on the air-gap and transfer it to the BP")"

  copyblock "$(t "エアギャップで実行（コピペ用）" "Run on the air-gapped machine (copy-paste)")" \
    "$(t "# cold-keys ロック解除" "# unlock cold-keys")" \
    "chmod u+rwx \$HOME/cold-keys" \
    "" \
    "cd \${NODE_HOME}" \
    "cardano-cli latest node new-counter \\" \
    "  --cold-verification-key-file \$HOME/cold-keys/node.vkey \\" \
    "  --counter-value ${_KES_NEW_COUNTER} \\" \
    "  --operational-certificate-issue-counter-file \\" \
    "    \$HOME/cold-keys/node.counter" \
    "" \
    "$(t "# カウンター確認（${_KES_NEW_COUNTER} と表示されれば OK）" "# check the counter (should show ${_KES_NEW_COUNTER})")" \
    "cardano-cli latest text-view decode-cbor \\" \
    "  --in-file \$HOME/cold-keys/node.counter | grep int | head -1" \
    "" \
    "cardano-cli latest node issue-op-cert \\" \
    "  --kes-verification-key-file \${NODE_HOME}/kes.vkey \\" \
    "  --cold-signing-key-file \$HOME/cold-keys/node.skey \\" \
    "  --operational-certificate-issue-counter \\" \
    "    \$HOME/cold-keys/node.counter \\" \
    "  --kes-period ${_KES_START} \\" \
    "  --out-file \${NODE_HOME}/node.cert" \
    "" \
    "$(t "# cold-keys 再ロック" "# re-lock cold-keys")" \
    "chmod a-rwx \$HOME/cold-keys" \
    "" \
    "$(t "# 転送前にハッシュを控える" "# note the hash before transferring")" \
    "sha256sum \${NODE_HOME}/node.cert"
  echo -e "  $(t "できた node.cert を USB で BP の \${NODE_HOME}/ にコピーしてください。" "Copy the new node.cert to \${NODE_HOME}/ on the BP via USB.")"
  echo

  local old_hash="" cert_hash
  [[ -f "${NODE_HOME}/node-bk-${_KES_TS}.cert" ]] && \
    old_hash=$(sha256sum "${NODE_HOME}/node-bk-${_KES_TS}.cert" | awk '{print $1}')

  while true; do
    press_enter "$(t "node.cert を BP にコピーしたら Enter を押してください" "Press Enter once node.cert is copied to the BP")"

    if [[ ! -f "${NODE_HOME}/node.cert" ]]; then
      err "$(t "\${NODE_HOME}/node.cert が見つかりません。" "\${NODE_HOME}/node.cert not found.")"
    elif [[ -n "$old_hash" ]] && [[ "$(sha256sum "${NODE_HOME}/node.cert" | awk '{print $1}')" == "$old_hash" ]]; then
      err "$(t "node.cert がまだ古いままです（更新前と同じファイル）。" "node.cert is still the old one (same as before the update).")"
    else
      # 再起動前に、新しい証明書の番号と開始期を確かめる
      local q disk start
      q=$(_kes_query "${NODE_HOME}/node.cert")
      disk=$(echo "$q"  | jq -r '.qKesOnDiskOperationalCertificateNumber // empty' 2>/dev/null || true)
      start=$(echo "$q" | jq -r '.qKesStartKesInterval // empty' 2>/dev/null || true)
      cert_hash=$(sha256sum "${NODE_HOME}/node.cert" | awk '{print $1}')
      echo
      echo -e "  $(t "node.cert ハッシュ" "node.cert hash")   : ${cert_hash}"
      echo -e "  $(t "証明書の番号      " "Cert number    ")   : ${disk:-?}  $(t "（期待値" "(expected") ${_KES_NEW_COUNTER})"
      echo -e "  $(t "開始 KES 期       " "Start KES period")   : ${start:-?}  $(t "（期待値" "(expected") ${_KES_START})"
      if [[ "$disk" == "$_KES_NEW_COUNTER" && "$start" == "$_KES_START" ]]; then
        ok "$(t "新しい node.cert の内容は正しいです" "The new node.cert looks correct")"
        warn "$(t "ハッシュがエアギャップ側と同じであることも確認してください" "Also confirm the hash matches the air-gap side")"
        confirm "$(t "STEP 4（ノード再起動）に進みますか？" "Go to STEP 4 (restart the node)?")" && return 0
        return 1
      elif [[ -z "$q" ]]; then
        warn "$(t "証明書の中身を確認できませんでした（ノードに問い合わせできません）。" "Could not inspect the cert (node query failed).")"
        confirm "$(t "ハッシュがエアギャップ側と一致していれば進めます。STEP 4 に進みますか？" "If the hash matches the air-gap side you can go on. Go to STEP 4?")" && return 0
        return 1
      else
        err "$(t "証明書の番号か開始期が期待値と違います。このまま再起動するとブロックを生成できません。" "The cert number or start period is wrong. Restarting with it would stop block production.")"
      fi
    fi
    if ! confirm "$(t "エアギャップで作り直す／コピーし直してから、もう一度確認しますか？" "Redo it on the air-gap / copy again and re-check?")"; then
      warn "$(t "中断しました。ノードは再起動していません。" "Aborted. The node has not been restarted.")"
      info "$(t "元に戻すには kes-bk-${_KES_TS}.* と node-bk-${_KES_TS}.cert を kes.* / node.cert に戻してください。" "To roll back, copy kes-bk-${_KES_TS}.* and node-bk-${_KES_TS}.cert back to kes.* / node.cert.")"
      press_enter
      return 1
    fi
  done
}

_kes_step4_restart() {
  section "$(t "STEP 4: ノード再起動・KES 確認" "STEP 4: Restart node & verify KES")"

  local service_name="cardano-node.service"
  if ! systemctl cat "$service_name" >/dev/null 2>&1; then
    service_name=$(systemctl list-units --type=service --all --plain --no-legend 2>/dev/null \
      | awk '{print $1}' | grep -m1 -i '^cardano-node' || true)
    service_name=${service_name:-cardano-node.service}
  fi

  info "$(t "ノードを再起動中（${service_name}）..." "Restarting the node (${service_name})...")"
  if ! sudo systemctl restart "${service_name}"; then
    err "$(t "ノードの再起動に失敗しました。手動で再起動してください。" "Failed to restart the node. Please restart it manually.")"
    press_enter; return
  fi

  # 起動直後は台帳の読み込み中で問い合わせに応答しない。応答するまで待つ（最大15分）。
  info "$(t "ノードが応答するまで待っています（最大15分。Ctrl+C で中断可）..." "Waiting for the node to answer queries (up to 15 min; Ctrl+C to stop)...")"
  local kes_info="" waited=0
  while (( waited < 900 )); do
    sleep 15; waited=$(( waited + 15 ))
    if ! systemctl is-active --quiet "${service_name}"; then
      err "$(t "ノードが停止しています（${service_name}）。ログを確認してください: journalctl -u ${service_name} -n 50" "The node is not running (${service_name}). Check: journalctl -u ${service_name} -n 50")"
      press_enter; return
    fi
    kes_info=$(_kes_query "${NODE_HOME}/node.cert")
    [[ -n "$kes_info" ]] && break
    printf "  %s\r" "$(t "待機中… ${waited}秒" "waiting… ${waited}s")"
  done
  echo

  local kes_healthy=false
  if [[ -n "$kes_info" ]]; then
    local kes_interval_ok disk_counter state_counter
    kes_interval_ok=$(echo "$kes_info" | jq -r '.qKesEndKesInterval > .qKesCurrentKesPeriod')
    disk_counter=$(echo "$kes_info"  | jq -r '.qKesOnDiskOperationalCertificateNumber // "?"')
    state_counter=$(echo "$kes_info" | jq -r '.qKesNodeStateOperationalCertificateNumber // "?"')

    echo
    info "$(t "KES 期間が有効      " "KES interval valid ") : ${kes_interval_ok}"
    info "$(t "証明書の番号        " "Cert number        ") : ${disk_counter}"
    info "$(t "チェーン上のカウンター" "On-chain counter   ") : ${state_counter}"

    # 証明書の番号は「チェーン上の値」か「その +1」でなければ拒否される
    local counter_ok=false
    if [[ "$disk_counter" =~ ^[0-9]+$ ]]; then
      if [[ "$state_counter" =~ ^[0-9]+$ ]]; then
        (( disk_counter == state_counter || disk_counter == state_counter + 1 )) && counter_ok=true
      else
        counter_ok=true   # ブロック未生成のプール
      fi
    fi

    if [[ "$kes_interval_ok" == "true" && "$counter_ok" == "true" ]]; then
      kes_healthy=true
      ok "$(t "KES 状態は正常です（期間有効・カウンター整合）" "KES status is healthy (interval valid, counters consistent)")"
    else
      err "$(t "KES 状態に問題があります。上の値を確認してください。" "KES status looks wrong. Check the values above.")"
    fi
  else
    warn "$(t "15分待ってもノードが応答しませんでした（台帳の読み込みが長引いている可能性があります）。" "The node did not answer within 15 minutes (it may still be loading the ledger).")"
    info "$(t "しばらくしてから [2] プール設定の確認 で KES の状態を確認してください。" "Check the KES status later with [2] Check pool config.")"
  fi

  echo
  warn "$(t "カウンターがチェーンに受理され実際に forge できるか確認できるのは次のブロック生成時です。" "Whether the counter is accepted on-chain and forging works can only be confirmed at the next block.")"
  warn "$(t "それまでバックアップ（kes-bk-* / node-bk-*）は削除しないことを推奨します。" "Until then, keep the backups (kes-bk-* / node-bk-*).")"
  if [[ "$kes_healthy" == "true" ]]; then
    confirm "$(t "それでも今すぐバックアップを削除しますか？" "Delete the backups now anyway?")" && {
      rm -f "${NODE_HOME}"/kes-bk-*.vkey "${NODE_HOME}"/kes-bk-*.skey "${NODE_HOME}"/node-bk-*.cert
      ok "$(t "バックアップファイルを削除しました" "Backup files deleted")"
    }
  else
    info "$(t "状態が確認できていないため、バックアップは保持します。" "Status unconfirmed, so backups are kept.")"
  fi
  press_enter
}

# =============================================================================
#  [4] プール情報を更新する
# =============================================================================

menu_pool_update() {
  clear
  section "$(t "プール情報を更新する" "Update pool info")"

  info "$(t "現在のプール設定を取得中..." "Fetching current pool settings...")"
  local pool_info
  pool_info=$(get_pool_info)

  if [[ -z "$pool_info" ]]; then
    warn "$(t "Koios からプール情報を取得できませんでした" "Could not fetch pool info from Koios")"
    info "$(t "pool.id / pool.id-bech32 が ${NODE_HOME}/ に存在するか確認してください" "Check that pool.id / pool.id-bech32 exist in ${NODE_HOME}/")"
    press_enter; return
  fi

  local pledge margin cost name ticker desc homepage meta_url meta_hash reward_addr
  pledge=$(echo "$pool_info"     | jq -r '.pledge // 0')
  margin=$(echo "$pool_info"     | jq -r '.margin // 0')
  cost=$(echo "$pool_info"       | jq -r '.fixed_cost // 0')
  name=$(echo "$pool_info"       | jq -r '.meta_json.name // ""')
  ticker=$(echo "$pool_info"     | jq -r '.meta_json.ticker // ""')
  desc=$(echo "$pool_info"       | jq -r '.meta_json.description // ""')
  homepage=$(echo "$pool_info"   | jq -r '.meta_json.homepage // ""')
  meta_url=$(echo "$pool_info"   | jq -r '.meta_url // ""')
  meta_hash=$(echo "$pool_info"  | jq -r '.meta_hash // ""')
  reward_addr=$(echo "$pool_info" | jq -r '.reward_addr // ""')

  # ── 登録内容の引き継ぎ確認（オーナー・報酬アドレス）──
  # ctool は stake.vkey をオーナー兼報酬アカウントとして証明書を作る。
  # 今の登録と違う場合に更新すると、オーナーや報酬アドレスが書き換わってしまう。
  local my_stake owners n_owners
  my_stake=$(cat "${NODE_HOME}/stake.addr" 2>/dev/null)
  owners=$(echo "$pool_info" | jq -r '.owners[]? // empty')
  n_owners=$(grep -c . <<< "$owners")
  if [[ -z "$my_stake" ]] || ! grep -qxF "$my_stake" <<< "$owners"; then
    err "$(t "stake.addr がこのプールのオーナーに含まれていません。中断します。" "stake.addr is not an owner of this pool. Aborting.")"
    press_enter; return
  fi
  if [[ $n_owners -gt 1 ]]; then
    err "$(t "オーナーが ${n_owners} 人います。ctool はオーナー 1 人のプールのみ対応です（全員の署名が必要なため）。" "This pool has ${n_owners} owners. ctool supports single-owner pools only (all owners must sign).")"
    press_enter; return
  fi
  if [[ "$reward_addr" != "$my_stake" ]]; then
    err "$(t "報酬アドレスが stake.addr と違います。ctool で更新すると報酬アドレスが変わるため中断します。" "The reward address differs from stake.addr. Updating with ctool would change it, so aborting.")"
    echo -e "  ${FG_GRAY}$(t "登録中" "Registered"): ${reward_addr}${NC}"
    press_enter; return
  fi

  # ── リレー（今の登録をすべて引き継ぐ）──  形式: 種類|ホスト|ポート
  local relays=() rl
  while IFS= read -r rl; do [[ -n "$rl" ]] && relays+=("$rl"); done < <(echo "$pool_info" | jq -r '.relays[]? |
      if (.ipv4 // "") != "" and (.ipv6 // "") != "" then "both|\(.ipv4),\(.ipv6)|\(.port // 6000)"
      elif (.ipv4 // "") != "" then "ipv4|\(.ipv4)|\(.port // 6000)"
      elif (.ipv6 // "") != "" then "ipv6|\(.ipv6)|\(.port // 6000)"
      elif (.dns  // "") != "" then "dns|\(.dns)|\(.port // 6000)"
      elif (.srv  // "") != "" then "srv|\(.srv)|"
      else empty end' 2>/dev/null)

  local pledge_ada margin_pct cost_ada
  pledge_ada=$(format_ada "$pledge")
  margin_pct=$(awk "BEGIN { printf \"%.2f\", ${margin} * 100 }")
  cost_ada=$(format_ada "$cost")

  echo -e "  ${FG_CYAN}── $(t "現在のプール設定" "Current pool settings")${NC}"
  echo -e "  pledge   : ${pledge_ada} ADA"
  echo -e "  margin   : ${margin_pct} %"
  echo -e "  cost     : ${cost_ada} ADA"
  echo -e "  name     : ${name}"
  echo -e "  ticker   : ${ticker}"
  echo -e "  desc     : ${desc:0:50}"
  echo -e "  homepage : ${homepage}"
  echo -e "  metadata : ${meta_url}"
  echo -e "  hash     : ${meta_hash}"
  _show_relays "${relays[@]}"
  echo -e "${SEP}"
  echo

  echo -e "  ${FG_WHITE}$(t "変更する番号を入力してください（複数可、例: 1 3 4）" "Enter the numbers to change (multiple allowed, e.g. 1 3 4)")${NC}"
  echo -e "  ${FG_GRAY}  1: pledge  2: margin  3: cost  4: metadata  5: $(t "リレー" "relays")${NC}"
  echo -e "  ${FG_GRAY}  $(t "b: 戻る" "b: back")${NC}"
  echo -en "  > "
  local nums
  read -r nums
  [[ -z "$nums" || "$nums" == "b" || "$nums" == "q" ]] && return

  get_params || { err "$(t "プロトコルパラメータを取得できません" "Cannot fetch protocol parameters")"; press_enter; return; }
  local min_cost
  min_cost=$(jq -r '.minPoolCost // 0' "${NODE_HOME}/params.json" 2>/dev/null)
  [[ "$min_cost" =~ ^[0-9]+$ ]] || min_cost=0

  local n v
  for n in $nums; do
    case $n in
      1)
        while true; do
          echo -en "  ${FG_WHITE}$(t "pledge（ADA・空欄で変更しない）" "pledge (ADA, empty = keep)")：${NC} "
          read -r v; [[ -z "$v" ]] && break
          if v=$(ada_to_lovelace "$v"); then pledge="$v"; break; fi
          err "$(t "数字で入力してください（例: 10000）" "Enter a number (e.g. 10000)")"
        done ;;
      2)
        while true; do
          echo -en "  ${FG_WHITE}$(t "margin（%・例: 3.0・空欄で変更しない）" "margin (%, e.g. 3.0, empty = keep)")：${NC} "
          read -r v; [[ -z "$v" ]] && break
          if [[ "$v" =~ ^[0-9]+(\.[0-9]+)?$ ]] && awk "BEGIN { exit !(${v} <= 100) }"; then
            margin=$(awk "BEGIN { printf \"%.6f\", ${v}/100 }"); break
          fi
          err "$(t "0〜100 の数字で入力してください" "Enter a number from 0 to 100")"
        done ;;
      3)
        while true; do
          echo -en "  ${FG_WHITE}$(t "cost（ADA・最小 $(format_ada $min_cost)・空欄で変更しない）" "cost (ADA, min $(format_ada $min_cost), empty = keep)")：${NC} "
          read -r v; [[ -z "$v" ]] && break
          if v=$(ada_to_lovelace "$v") && [[ $v -ge $min_cost ]]; then cost="$v"; break; fi
          err "$(t "最小値 $(format_ada $min_cost) ADA 以上の数字で入力してください" "Enter a number of at least $(format_ada $min_cost) ADA")"
        done ;;
      4) _pool_update_metadata || { press_enter; return; } ;;
      5) _pool_update_relays   || { press_enter; return; } ;;
    esac
  done

  if [[ ${#relays[@]} -eq 0 ]]; then
    err "$(t "リレーが 1 つもありません。5 でリレーを入力してください。" "No relays. Enter relays with 5.")"
    press_enter; return
  fi
  if [[ -z "$meta_url" || ! "$meta_hash" =~ ^[0-9a-f]{64}$ ]]; then
    err "$(t "メタデータの URL かハッシュがありません。4 で設定してください。" "Metadata URL or hash is missing. Set it with 4.")"
    press_enter; return
  fi

  margin_pct=$(awk "BEGIN { printf \"%.2f\", ${margin} * 100 }")
  echo
  echo -e "  ${FG_CYAN}── $(t "変更後の設定（確認）" "New settings (review)")${NC}"
  echo -e "  pledge   : $(format_ada $pledge) ADA（${pledge} lovelace）"
  echo -e "  margin   : ${margin_pct} %（${margin}）"
  echo -e "  cost     : $(format_ada $cost) ADA（${cost} lovelace）"
  echo -e "  name     : ${name}"
  echo -e "  ticker   : ${ticker}"
  echo -e "  metadata : ${meta_url}"
  echo -e "  hash     : ${meta_hash}"
  _show_relays "${relays[@]}"
  echo -e "  owner / reward : stake.addr"
  echo -e "${SEP}"

  confirm "$(t "この内容で pool.cert を生成しますか？" "Generate pool.cert with these settings?")" || return

  _pool_update_trip1 "$pledge" "$margin" "$cost" "$meta_url" "$meta_hash" "${relays[@]}" || { press_enter; return; }
  _pool_update_trip2
}

# リレー一覧の表示（種類|ホスト|ポート）
_show_relays() {
  local r k h p i=1
  [[ $# -eq 0 ]] && { echo -e "  relays   : ${FG_RED}$(t "なし" "none")${NC}"; return; }
  for r in "$@"; do
    IFS='|' read -r k h p <<< "$r"
    echo -e "  relay ${i}  : ${h}${p:+:${p}}  ${FG_GRAY}(${k})${NC}"
    i=$(( i + 1 ))
  done
}

# メタデータの変更（呼び出し元の name ticker desc homepage meta_url meta_hash を書き換える）
_pool_update_metadata() {
  local v
  info "$(t "空欄で Enter を押すと、今の値のままになります。" "Press Enter on an empty line to keep the current value.")"
  while true; do
    echo -en "  ${FG_WHITE}name（$(t "50 文字以内" "max 50 chars")）[${name}]：${NC} "; read -r v
    [[ -n "$v" ]] && name="$v"
    [[ ${#name} -ge 1 && ${#name} -le 50 ]] && break
    err "$(t "1〜50 文字で入力してください" "Enter 1-50 characters")"
  done
  while true; do
    echo -en "  ${FG_WHITE}ticker（$(t "英大文字・数字 3〜5 文字" "3-5 uppercase letters/digits")）[${ticker}]：${NC} "; read -r v
    [[ -n "$v" ]] && ticker="$v"
    [[ "$ticker" =~ ^[A-Z0-9]{3,5}$ ]] && break
    err "$(t "英大文字・数字 3〜5 文字で入力してください" "Enter 3-5 uppercase letters/digits")"
  done
  while true; do
    echo -en "  ${FG_WHITE}description（$(t "255 文字以内" "max 255 chars")）[${desc:0:30}…]：${NC} "; read -r v
    [[ -n "$v" ]] && desc="$v"
    [[ ${#desc} -le 255 ]] && break
    err "$(t "255 文字以内で入力してください" "Enter at most 255 characters")"
  done
  while true; do
    echo -en "  ${FG_WHITE}homepage（$(t "64 文字以内" "max 64 chars")）[${homepage}]：${NC} "; read -r v
    [[ -n "$v" ]] && homepage="$v"
    [[ ${#homepage} -le 64 ]] && break
    err "$(t "64 文字以内で入力してください" "Enter at most 64 characters")"
  done
  while true; do
    echo -en "  ${FG_WHITE}metadata URL（$(t "64 バイト以内" "max 64 bytes")）[${meta_url}]：${NC} "; read -r v
    [[ -n "$v" ]] && meta_url="$v"
    [[ "$meta_url" =~ ^https?:// && $(printf '%s' "$meta_url" | wc -c) -le 64 ]] && break
    err "$(t "http(s):// で始まる 64 バイト以内の URL を入力してください" "Enter an http(s):// URL of at most 64 bytes")"
  done

  jq -n \
    --arg name "$name" --arg ticker "$ticker" \
    --arg description "$desc" --arg homepage "$homepage" \
    '{name: $name, ticker: $ticker, description: $description, homepage: $homepage}' \
    > "${NODE_HOME}/poolMetaData.json"

  meta_hash=$(cardano-cli latest stake-pool metadata-hash \
    --pool-metadata-file "${NODE_HOME}/poolMetaData.json" 2>/dev/null | tr -d '[:space:]')
  if [[ ! "$meta_hash" =~ ^[0-9a-f]{64}$ ]]; then
    err "$(t "メタデータのハッシュを計算できませんでした" "Could not compute the metadata hash")"
    return 1
  fi
  echo "$meta_hash" > "${NODE_HOME}/poolMetaDataHash.txt"
  ok "$(t "poolMetaData.json を生成しました（hash: ${meta_hash}）" "Generated poolMetaData.json (hash: ${meta_hash})")"
  warn "$(t "${NODE_HOME}/poolMetaData.json を ${meta_url} にアップロードしてください" "Upload ${NODE_HOME}/poolMetaData.json to ${meta_url}")"

  # アップロードされた中身が、登録するハッシュと同じか確かめる
  local tmp="${NODE_HOME}/poolMetaData.check.json" got
  while true; do
    press_enter "$(t "アップロード完了後、Enter を押してください" "Press Enter once the upload is complete")"
    rm -f "$tmp"
    curl -sfL --max-time 20 "$meta_url" -o "$tmp" 2>/dev/null
    got=$(cardano-cli latest stake-pool metadata-hash --pool-metadata-file "$tmp" 2>/dev/null | tr -d '[:space:]')
    rm -f "$tmp"
    if [[ "$got" == "$meta_hash" ]]; then
      ok "$(t "URL の中身とハッシュが一致しました" "The content at the URL matches the hash")"
      return 0
    fi
    if [[ -z "$got" ]]; then
      warn "$(t "URL から取得できませんでした" "Could not fetch the URL")"
    else
      err "$(t "URL の中身が違います（取得: ${got}）" "The content at the URL differs (got: ${got})")"
    fi
    confirm "$(t "もう一度確認しますか？（N で中断）" "Check again? (N to abort)")" || return 1
  done
}

# リレーの入力（呼び出し元の relays を置き換える）
_pool_update_relays() {
  local line host port list=()
  info "$(t "リレーを 1 行に 1 つ、ホスト:ポート の形で入力してください（例: 203.0.113.10:6000 / relay1.example.com:6000 / [2001:db8::1]:6000）。" "Enter one relay per line as host:port (e.g. 203.0.113.10:6000 / relay1.example.com:6000 / [2001:db8::1]:6000).")"
  info "$(t "今登録しているリレーもすべて入力し直してください。空行で終了します。" "Re-enter all relays you keep. An empty line finishes.")"
  while true; do
    echo -en "  ${FG_WHITE}relay $(( ${#list[@]} + 1 ))：${NC} "
    read -r line
    [[ -z "$line" ]] && break
    if [[ "$line" =~ ^\[([0-9a-fA-F:]+)\]:([0-9]{1,5})$ ]]; then
      list+=("ipv6|${BASH_REMATCH[1]}|${BASH_REMATCH[2]}")
    elif [[ "$line" =~ ^([0-9]{1,3}(\.[0-9]{1,3}){3}):([0-9]{1,5})$ ]]; then
      list+=("ipv4|${BASH_REMATCH[1]}|${BASH_REMATCH[3]}")
    elif [[ "$line" =~ ^([A-Za-z0-9.-]+\.[A-Za-z]{2,}):([0-9]{1,5})$ && ${#BASH_REMATCH[1]} -le 64 ]]; then
      list+=("dns|${BASH_REMATCH[1]}|${BASH_REMATCH[2]}")
    else
      err "$(t "形式が違います（ホスト:ポート）" "Wrong format (host:port)")"
    fi
  done
  if [[ ${#list[@]} -eq 0 ]]; then
    warn "$(t "入力がないため、リレーは変更しません。" "No input; relays are unchanged.")"
    return 0
  fi
  relays=("${list[@]}")
}

_pool_update_trip1() {
  local pledge="$1" margin="$2" cost="$3" meta_url="$4" meta_hash="$5"
  shift 5
  local r k h p v4 v6 relay_lines=()
  for r in "$@"; do
    IFS='|' read -r k h p <<< "$r"
    case "$k" in
      ipv4) relay_lines+=("  --pool-relay-ipv4 ${h} --pool-relay-port ${p} \\") ;;
      ipv6) relay_lines+=("  --pool-relay-ipv6 ${h} --pool-relay-port ${p} \\") ;;
      both) v4="${h%%,*}"; v6="${h#*,}"
            relay_lines+=("  --pool-relay-ipv4 ${v4} --pool-relay-ipv6 ${v6} --pool-relay-port ${p} \\") ;;
      dns)  relay_lines+=("  --single-host-pool-relay ${h} --pool-relay-port ${p} \\") ;;
      srv)  relay_lines+=("  --multi-host-pool-relay ${h} \\") ;;
    esac
  done

  section "$(t "TRIP 1: BP → エアギャップ（pool.cert 生成）" "TRIP 1: BP → air-gap (generate pool.cert)")"

  # 前回の pool.cert を退避（古い証明書を誤って送る事故を防ぐ）
  local ts; ts=$(date +%Y%m%d-%H%M%S)
  [[ -f "${NODE_HOME}/pool.cert" ]] && mv "${NODE_HOME}/pool.cert" "${NODE_HOME}/pool.cert.bk-${ts}"

  copyblock "$(t "エアギャップで実行（コピペ用）" "Run on the air-gapped machine (copy-paste)")" \
    "$(t "# cold-keys ロック解除" "# unlock cold-keys")" \
    "chmod u+rwx \$HOME/cold-keys" \
    "" \
    "cardano-cli latest stake-pool registration-certificate \\" \
    "  --cold-verification-key-file \$HOME/cold-keys/node.vkey \\" \
    "  --vrf-verification-key-file \${NODE_HOME}/vrf.vkey \\" \
    "  --pool-pledge ${pledge} \\" \
    "  --pool-cost ${cost} \\" \
    "  --pool-margin ${margin} \\" \
    "  --pool-reward-account-verification-key-file \${NODE_HOME}/stake.vkey \\" \
    "  --pool-owner-stake-verification-key-file \${NODE_HOME}/stake.vkey \\" \
    "  --mainnet \\" \
    "${relay_lines[@]}" \
    "  --metadata-url ${meta_url} \\" \
    "  --metadata-hash ${meta_hash} \\" \
    "  --out-file \${NODE_HOME}/pool.cert" \
    "" \
    "$(t "# cold-keys 再ロック" "# re-lock cold-keys")" \
    "chmod a-rwx \$HOME/cold-keys"

  echo -e "  $(t "エアギャップの \${NODE_HOME} に必要なファイル（なければ USB で転送）：" "Files needed in \${NODE_HOME} on the air-gap (transfer via USB if missing):")"
  echo -e "  ${FG_GRAY}  - vrf.vkey${NC}"
  echo -e "  ${FG_GRAY}  - stake.vkey${NC}"
  echo
  info "$(t "生成した pool.cert を、BP の ${NODE_HOME}/ にコピーしてください。" "Copy the generated pool.cert to ${NODE_HOME}/ on the BP.")"

  while true; do
    press_enter "$(t "pool.cert を BP に置いたら Enter を押してください" "Press Enter once pool.cert is on the BP")"
    if [[ -s "${NODE_HOME}/pool.cert" ]] && jq -e '.cborHex' "${NODE_HOME}/pool.cert" >/dev/null 2>&1; then
      ok "$(t "pool.cert を確認しました" "pool.cert found")"
      return 0
    fi
    err "$(t "${NODE_HOME}/pool.cert が見つからないか、中身が正しくありません" "${NODE_HOME}/pool.cert is missing or invalid")"
    confirm "$(t "もう一度確認しますか？（N で中断）" "Check again? (N to abort)")" || return 1
  done
}

_pool_update_trip2() {
  section "$(t "TRIP 2: Tx 作成→エアギャップ（署名）" "TRIP 2: Build tx → air-gap (sign)")"

  reset_tx_files
  info "$(t "tx.raw を作成中です。しばらくお待ちください…" "Building tx.raw, please wait…")"
  info "$(t "（作成後、この tx.raw をエアギャップに貼り付けて署名します）" "(after building, paste this tx.raw on the air-gap and sign it)")"
  local result pay_balance tx_in
  result=$(get_payment_balance)
  pay_balance=$(awk '{print $1}' <<< "${result}")
  tx_in=$(awk '{$1=""; print $0}' <<< "${result}")
  if [[ -z "${tx_in// /}" || ! "$pay_balance" =~ ^[0-9]+$ || "$pay_balance" -eq 0 ]]; then
    err "$(t "payment アドレスに利用可能な UTxO がありません。" "No usable UTxO at the payment address.")"
    press_enter; return
  fi

  get_params || { err "$(t "プロトコルパラメータを取得できません" "Cannot fetch protocol parameters")"; press_enter; return; }
  local pay_addr; pay_addr=$(cat "${NODE_HOME}/payment.addr")

  # 署名は payment.skey・node.skey・stake.skey（オーナー）の 3 つ
  local fee
  fee=$(estimate_fee 3 1 ${tx_in} \
    --tx-out "${pay_addr}+0" \
    --certificate-file "${NODE_HOME}/pool.cert") \
    || { err "$(t "手数料を計算できませんでした" "Could not calculate the fee")"; press_enter; return; }

  local change=$(( pay_balance - fee ))
  local ttl; ttl=$(get_ttl)

  build_tx_raw ${tx_in} \
    --tx-out "${pay_addr}+${change}" \
    --certificate-file "${NODE_HOME}/pool.cert" \
    --invalid-hereafter ${ttl} --fee ${fee} || { press_enter; return; }

  ok "$(t "tx.raw を生成しました" "Built tx.raw")"
  show_txraw
  show_airgap_sign_pool "tx.raw" "tx.signed"
  if tx_submit "tx.signed"; then
    ok "$(t "プール情報を更新しました" "Pool info updated")"
    info "$(t "新しい設定は次のエポック境界で切り替わります（報酬計算への反映はその後）。" "The new settings switch over at the next epoch boundary (reward calculation follows after that).")"
  else
    err "$(t "プール情報は更新されていません（送信に失敗）。上記エラーを確認してください。" "Pool info was NOT updated (submission failed). Check the error above.")"
  fi
  press_enter
}

# =============================================================================
#  [5] DRep へ委任をする
# =============================================================================

menu_drep_delegate() {
  clear
  section "$(t "DRep へ委任をする" "Delegate to a DRep")"

  info "$(t "現在の DRep 委任状況を確認中..." "Checking current DRep delegation...")"
  local stake_addr
  stake_addr=$(cat "${NODE_HOME}/stake.addr" 2>/dev/null || echo "")
  local drep_delegation=""

  if [[ -n "$stake_addr" ]]; then
    drep_delegation=$(curl -s "https://api.koios.rest/api/v1/account_info" \
      -H "Content-Type: application/json" \
      -d "{\"_stake_addresses\":[\"${stake_addr}\"]}" 2>/dev/null \
      | jq -r '.[0].drep_id // ""')
  fi

  echo
  local drep_display
  case "${drep_delegation}" in
    "") drep_display="$(t "未委任" "not delegated")" ;;
    drep_always_abstain) drep_display="$(t "棄権（always-abstain）" "abstain (always-abstain)")" ;;
    drep_always_no_confidence) drep_display="$(t "不信任（always-no-confidence）" "no-confidence (always-no-confidence)")" ;;
    *) drep_display="${drep_delegation}" ;;
  esac
  echo -e "  $(t "現在の委任先" "Current delegation") : ${drep_display}"
  echo -e "${SEP}"
  echo

  menu_select "$(t "委任方法を選択" "Choose delegation")" \
    "[1]  $(t "DRep に委任する" "Delegate to a DRep")" \
    "[2]  $(t "棄権する（always-abstain）" "Abstain (always-abstain)")" \
    "[3]  $(t "不信任にする（always-no-confidence）" "No-confidence (always-no-confidence)")" \
    "[b]  $(t "戻る" "Back")"
  local choice=$?

  local drep_opt=""

  case $choice in
    0)
      echo -en "  ${FG_WHITE}$(t "DRep ID（drep1... / b: 戻る）" "DRep ID (drep1... / b: back)")：${NC} "
      local drep_id; read -r drep_id
      [[ -z "$drep_id" || "$drep_id" == "b" || "$drep_id" == "q" ]] && return

      info "$(t "DRep 情報を確認中..." "Checking DRep info...")"
      local drep_info
      drep_info=$(get_drep_info "$drep_id")

      if [[ -z "$drep_info" ]]; then
        err "$(t "DRep が見つかりませんでした" "DRep not found"): ${drep_id}"
        press_enter; return
      fi

      local drep_name
      drep_name=$(echo "$drep_info" | jq -r ".given_name // \"$(t "不明" "unknown")\"")
      echo -e "  DRep ID : ${drep_id}"
      echo -e "  $(t "DRep 名" "DRep name") : ${drep_name}"
      echo

      confirm "$(t "この DRep に委任しますか？" "Delegate to this DRep?")" || return
      drep_opt="--drep-key-hash ${drep_id}"
      ;;
    1) confirm "$(t "常に棄権（always-abstain）に設定しますか？" "Set to always abstain (always-abstain)?")" || return
       drep_opt="--always-abstain" ;;
    2) confirm "$(t "常に不信任（always-no-confidence）に設定しますか？" "Set to always no-confidence (always-no-confidence)?")" || return
       drep_opt="--always-no-confidence" ;;
    99) return ;;
  esac

  mkdir -p "${GOVERNANCE_DIR}"

  # shellcheck disable=SC2086
  cardano-cli latest stake-address vote-delegation-certificate \
    --stake-verification-key-file "${NODE_HOME}/stake.vkey" \
    ${drep_opt} \
    --out-file "${GOVERNANCE_DIR}/drep-deleg.cert"
  ok "$(t "drep-deleg.cert を生成しました" "Built drep-deleg.cert")"

  # 古い tx を必ず削除（再署名されないまま古い署名ファイルを送信する事故を防ぐ）
  rm -f "${GOVERNANCE_DIR}/tx.raw" "${GOVERNANCE_DIR}/tx.signed" "${NODE_HOME}/tx.draft"

  info "$(t "tx.raw を作成中です。しばらくお待ちください…" "Building tx.raw, please wait…")"
  info "$(t "（作成後、この tx.raw をエアギャップに貼り付けて署名します）" "(after building, paste this tx.raw on the air-gap and sign it)")"
  local result pay_balance tx_in
  result=$(get_payment_balance)
  pay_balance=$(awk '{print $1}' <<< "${result}")
  tx_in=$(awk '{$1=""; print $0}' <<< "${result}")

  if [[ -z "${tx_in// /}" || ! "$pay_balance" =~ ^[0-9]+$ || "$pay_balance" -eq 0 ]]; then
    err "$(t "payment アドレスに利用可能な UTxO がありません（残高: ${pay_balance}）。" "No usable UTxO at the payment address (balance: ${pay_balance}).")"
    info "$(t "ノードが同期しているか、payment.addr に資金があるか確認してください。" "Check that the node is synced and payment.addr has funds.")"
    press_enter; return
  fi
  info "$(t "使用する入力: ${tx_in# }" "Using input: ${tx_in# }")"

  get_params

  cardano-cli latest transaction build-raw \
    ${tx_in} \
    --tx-out "$(cat ${NODE_HOME}/payment.addr)+0" \
    --certificate-file "${GOVERNANCE_DIR}/drep-deleg.cert" \
    --invalid-hereafter 0 --fee 0 \
    --out-file "${NODE_HOME}/tx.draft" 2>/dev/null

  local fee
  fee=$(cardano-cli latest transaction calculate-min-fee \
    --tx-body-file "${NODE_HOME}/tx.draft" \
    --protocol-params-file "${NODE_HOME}/params.json" \
    --tx-in-count "$(count_tx_ins "$tx_in")" --tx-out-count 1 --witness-count 2 \
    2>/dev/null)
  fee=$(parse_fee "$fee") || { err "$(t "手数料を計算できませんでした" "Could not calculate the fee")"; press_enter; return; }

  local change=$(( pay_balance - fee ))
  local ttl; ttl=$(get_ttl)

  local build_err
  build_err=$(cardano-cli latest transaction build-raw \
    ${tx_in} \
    --tx-out "$(cat ${NODE_HOME}/payment.addr)+${change}" \
    --certificate-file "${GOVERNANCE_DIR}/drep-deleg.cert" \
    --invalid-hereafter ${ttl} --fee ${fee} \
    --out-file "${GOVERNANCE_DIR}/tx.raw" 2>&1)

  if [[ ! -s "${GOVERNANCE_DIR}/tx.raw" ]]; then
    err "$(t "tx.raw のビルドに失敗しました。" "Failed to build tx.raw.")"
    [[ -n "$build_err" ]] && echo -e "  ${FG_GRAY}${build_err}${NC}"
    press_enter; return
  fi

  show_txraw "tx.raw"
  show_airgap_sign_stake "tx.raw" "tx.signed"
  if tx_submit "tx.signed"; then
    ok "$(t "DRep 委任が完了しました" "DRep delegation complete")"
  else
    err "$(t "DRep 委任は完了していません（送信に失敗）。上記エラーを確認してください。" "DRep delegation did NOT complete (submission failed). Check the error above.")"
  fi
  press_enter
}

# =============================================================================
#  [6] ガバナンス投票をする
# =============================================================================

menu_governance_vote() {
  clear
  section "$(t "ガバナンス投票をする" "Governance vote")"

  mkdir -p "${GOVERNANCE_DIR}"

  info "$(t "SPO 投票可能なガバナンスアクションを取得中..." "Fetching governance actions an SPO can vote on...")"
  local gov_state
  gov_state=$(cardano-cli latest query gov-state ${NETWORK} 2>/dev/null || echo "")

  if [[ -z "$gov_state" ]]; then
    err "$(t "ガバナンス状態を取得できません" "Cannot fetch governance state")"
    press_enter; return
  fi

  local actions
  actions=$(echo "$gov_state" | jq -r '
    .proposals[] |
    select(
      .proposalProcedure.govAction.tag == "HardForkInitiation" or
      .proposalProcedure.govAction.tag == "ParameterChange" or
      .proposalProcedure.govAction.tag == "NoConfidence" or
      .proposalProcedure.govAction.tag == "UpdateCommittee" or
      .proposalProcedure.govAction.tag == "InfoAction"
    ) |
    "\(.actionId.txId)|\(.actionId.govActionIx)|\(.proposalProcedure.govAction.tag)|\(.proposalProcedure.anchor.url // "")|\(.proposalProcedure.anchor.dataHash // "")"
  ' 2>/dev/null || echo "")

  local action_ids=() action_idxs=() action_types=() action_urls=() action_hashes=()
  if [[ -n "$actions" ]]; then
    while IFS='|' read -r aid aidx atype aurl ahash; do
      action_ids+=("$aid")
      action_idxs+=("$aidx")
      action_types+=("$atype")
      action_urls+=("$aurl")
      action_hashes+=("$ahash")
    done <<< "$actions"
  fi

  if [[ ${#action_ids[@]} -eq 0 ]]; then
    info "$(t "現在投票可能な提案はありません" "No proposals available to vote on right now")"
    press_enter; return
  fi

  local menu_items=()
  for ((i=0; i<${#action_ids[@]}; i++)); do
    menu_items+=("[$(( i+1 ))]  ${action_types[$i]} — ${action_ids[$i]}#${action_idxs[$i]}")
  done
  menu_items+=("[m]  $(t "ガバナンスアクション ID を手動入力" "Enter a governance action ID manually")")
  menu_items+=("[b]  $(t "戻る" "Back")")

  echo
  menu_select "$(t "投票する提案を選択" "Choose a proposal to vote on")" "${menu_items[@]}"
  local choice=$?

  local action_id="" action_index="0"

  if [[ $choice -eq 99 ]]; then
    return
  elif [[ $choice -eq $(( ${#menu_items[@]} - 2 )) ]]; then
    echo -en "  ${FG_WHITE}$(t "Action ID（例: txhash#0 / b: 戻る）" "Action ID (e.g. txhash#0 / b: back)")：${NC} "
    local raw_input; read -r raw_input
    [[ -z "$raw_input" || "$raw_input" == "b" || "$raw_input" == "q" ]] && return
    if [[ "$raw_input" == *"#"* ]]; then
      action_id="${raw_input%#*}"
      action_index="${raw_input##*#}"
    else
      action_id="$raw_input"
      action_index="0"
      warn "$(t "インデックス指定がないため #0 とみなします。" "No index given; assuming #0.")"
    fi
    if [[ ! "$action_id" =~ ^[0-9a-f]{64}$ || ! "$action_index" =~ ^[0-9]+$ ]]; then
      err "$(t "Action ID の形式が違います（64 桁の16進数 #番号）" "Invalid action ID (64 hex characters #index)")"
      press_enter; return
    fi
  elif [[ $choice -lt ${#action_ids[@]} ]]; then
    action_id="${action_ids[$choice]}"
    action_index="${action_idxs[$choice]}"
    local anchor_url="${action_urls[$choice]}"
    local anchor_expected="${action_hashes[$choice]}"

    if [[ -n "$anchor_url" ]]; then
      info "$(t "アンカーデータを確認中..." "Verifying anchor data...")"
      local anchor_hash
      # ipfs:// アンカーは IPFS_GATEWAY_URI が必須。未設定なら公開ゲートウェイを既定にする。
      anchor_hash=$(IPFS_GATEWAY_URI="${IPFS_GATEWAY_URI:-https://ipfs.io}" \
        cardano-cli hash anchor-data --url "$anchor_url" 2>/dev/null || echo "")
      echo -e "  $(t "種別" "Type") : ${action_types[$choice]}"
      echo -e "  URL  : ${anchor_url}"
      if [[ -z "$anchor_hash" ]]; then
        warn "$(t "アンカーデータを取得できませんでした（URL到達不可の可能性）" "Could not fetch anchor data (URL may be unreachable)")"
      elif [[ "$anchor_hash" == "$anchor_expected" ]]; then
        ok "$(t "ハッシュ検証: 一致（オンチェーン値と一致）" "Hash check: match (matches the on-chain value)")"
      else
        err "$(t "ハッシュ不一致！ 改ざんの可能性があります。" "Hash mismatch! The data may have been tampered with.")"
        echo -e "  $(t "オンチェーン" "On-chain") : ${anchor_expected}"
        echo -e "  $(t "実取得      " "Fetched ") : ${anchor_hash}"
        confirm "$(t "それでも投票を続けますか？" "Vote anyway?")" || return
      fi
      echo
    fi
  fi

  menu_select "$(t "投票内容を選択" "Choose your vote")" "[1]  Yes" "[2]  No" "[3]  Abstain" "[b]  $(t "戻る" "Back")"
  local vote_choice=$?

  local vote_opt="" vote_label=""
  case $vote_choice in
    0) vote_opt="--yes";     vote_label="Yes" ;;
    1) vote_opt="--no";      vote_label="No" ;;
    2) vote_opt="--abstain"; vote_label="Abstain" ;;
    99) return ;;
  esac

  local rationale_opts=""
  confirm "$(t "rationale（投票理由）を添付しますか？" "Attach a rationale (reason for the vote)?")" && {
    echo -en "  ${FG_WHITE}$(t "rationale の URL" "Rationale URL")：${NC} "
    local rationale_url; read -r rationale_url
    info "$(t "ハッシュを計算中..." "Computing hash...")"
    local rationale_hash
    rationale_hash=$(IPFS_GATEWAY_URI="${IPFS_GATEWAY_URI:-https://ipfs.io}" \
      cardano-cli hash anchor-data --url "$rationale_url" 2>/dev/null || echo "")
    echo -e "  URL  : ${rationale_url}"
    echo -e "  Hash : ${rationale_hash}"
    if [[ -z "$rationale_hash" ]]; then
      warn "$(t "rationale のハッシュを取得できませんでした。rationale なしで続行します。" "Could not get the rationale hash; continuing without a rationale.")"
    else
      rationale_opts="--anchor-url ${rationale_url} --anchor-data-hash ${rationale_hash}"
    fi
  }

  echo
  echo -e "  ${FG_CYAN}── $(t "投票内容の確認" "Review your vote")${NC}"
  echo -e "  $(t "提案     " "Proposal ") : ${action_id}"
  echo -e "  $(t "投票     " "Vote     ") : ${vote_label}"
  [[ -n "$rationale_opts" ]] && echo -e "  rationale : $(t "あり" "yes")"
  [[ -z "$rationale_opts" ]] && echo -e "  rationale : $(t "なし" "no")"
  echo -e "${SEP}"

  confirm "$(t "この内容で投票しますか？" "Cast this vote?")" || return

  # vote create はコールド検証鍵(node.vkey)を要求するため、エアギャップで実行する。
  rm -f "${GOVERNANCE_DIR}/vote.json"

  section "$(t "STEP A: エアギャップで vote.json を生成" "STEP A: Generate vote.json on the air-gap")"
  local cl=()
  cl+=("$(t "# cold-keys ロック解除" "# unlock cold-keys")")
  cl+=("chmod u+rwx \$HOME/cold-keys")
  cl+=("")
  cl+=("cardano-cli conway governance vote create \\")
  cl+=("  ${vote_opt} \\")
  cl+=("  --governance-action-tx-id ${action_id} \\")
  cl+=("  --governance-action-index ${action_index} \\")
  cl+=("  --cold-verification-key-file \$HOME/cold-keys/node.vkey \\")
  [[ -n "$rationale_opts" ]] && cl+=("  ${rationale_opts} \\")
  cl+=("  --out-file \$HOME/vote.json")
  cl+=("")
  cl+=("$(t "# cold-keys 再ロック" "# re-lock cold-keys")")
  cl+=("chmod a-rwx \$HOME/cold-keys")
  cl+=("")
  cl+=("$(t "# vote.json を BP 貼り付け用のヒアドキュメント形式で表示" "# print vote.json as a heredoc to paste on the BP")")
  cl+=("{ echo \"cat > vote.json << EOF\"; cat \$HOME/vote.json; echo; echo EOF; }")
  copyblock "$(t "エアギャップで実行（コピペ用）" "Run on the air-gapped machine (copy-paste)")" "${cl[@]}"

  echo
  info "$(t "上記の最後の出力（cat > vote.json << EOF … EOF）を、" "Run the last output above (cat > vote.json << EOF … EOF)")"
  info "$(t "BP の ${NODE_HOME} で実行すると vote.json が作成されます。" "in ${NODE_HOME} on the BP to create vote.json.")"
  echo
  if confirm "$(t "代わりに ctool に直接貼り付けて取り込みますか？（heredocで作成済みなら No）" "Paste it into ctool directly instead? (No if you already created it via heredoc)")"; then
    paste_signed_file "${GOVERNANCE_DIR}/vote.json" || { press_enter; return; }
  else
    press_enter "$(t "vote.json を ${GOVERNANCE_DIR}/ に用意したら Enter を押してください" "Place vote.json in ${GOVERNANCE_DIR}/ then press Enter")"
  fi

  if [[ ! -s "${GOVERNANCE_DIR}/vote.json" ]]; then
    err "$(t "vote.json が取り込めていません。" "vote.json was not imported.")"
    press_enter; return
  fi
  ok "$(t "vote.json を取り込みました" "vote.json imported")"

  section "$(t "STEP B: 投票 tx をビルド → エアギャップ署名 → 送信" "STEP B: Build vote tx → air-gap sign → submit")"

  # 古い tx を必ず削除（再署名されないまま古い署名ファイルを送信する事故を防ぐ）
  rm -f "${GOVERNANCE_DIR}/tx.raw" "${GOVERNANCE_DIR}/tx.signed" "${NODE_HOME}/tx.draft"

  info "$(t "tx.raw を作成中です。しばらくお待ちください…" "Building tx.raw, please wait…")"
  info "$(t "（作成後、この tx.raw をエアギャップに貼り付けて署名します）" "(after building, paste this tx.raw on the air-gap and sign it)")"
  local result pay_balance tx_in
  result=$(get_payment_balance)
  pay_balance=$(awk '{print $1}' <<< "${result}")
  tx_in=$(awk '{$1=""; print $0}' <<< "${result}")

  if [[ -z "${tx_in// /}" || ! "$pay_balance" =~ ^[0-9]+$ || "$pay_balance" -eq 0 ]]; then
    err "$(t "payment アドレスに利用可能な UTxO がありません（残高: ${pay_balance}）。" "No usable UTxO at the payment address (balance: ${pay_balance}).")"
    info "$(t "ノードが同期しているか、payment.addr に資金があるか確認してください。" "Check that the node is synced and payment.addr has funds.")"
    press_enter; return
  fi
  info "$(t "使用する入力: ${tx_in# }" "Using input: ${tx_in# }")"

  get_params

  cardano-cli latest transaction build-raw \
    ${tx_in} \
    --tx-out "$(cat ${NODE_HOME}/payment.addr)+0" \
    --vote-file "${GOVERNANCE_DIR}/vote.json" \
    --invalid-hereafter 0 --fee 0 \
    --out-file "${NODE_HOME}/tx.draft" 2>/dev/null

  local fee
  fee=$(cardano-cli latest transaction calculate-min-fee \
    --tx-body-file "${NODE_HOME}/tx.draft" \
    --protocol-params-file "${NODE_HOME}/params.json" \
    --tx-in-count "$(count_tx_ins "$tx_in")" --tx-out-count 1 --witness-count 2 \
    2>/dev/null)
  fee=$(parse_fee "$fee") || { err "$(t "手数料を計算できませんでした" "Could not calculate the fee")"; press_enter; return; }

  local change=$(( pay_balance - fee ))
  local ttl; ttl=$(get_ttl)

  local build_err
  build_err=$(cardano-cli latest transaction build-raw \
    ${tx_in} \
    --tx-out "$(cat ${NODE_HOME}/payment.addr)+${change}" \
    --vote-file "${GOVERNANCE_DIR}/vote.json" \
    --invalid-hereafter ${ttl} --fee ${fee} \
    --out-file "${GOVERNANCE_DIR}/tx.raw" 2>&1)

  if [[ ! -s "${GOVERNANCE_DIR}/tx.raw" ]]; then
    err "$(t "tx.raw のビルドに失敗しました。" "Failed to build tx.raw.")"
    [[ -n "$build_err" ]] && echo -e "  ${FG_GRAY}${build_err}${NC}"
    press_enter; return
  fi

  show_txraw "tx.raw"
  show_airgap_sign_node "tx.raw" "tx.signed"
  if tx_submit "tx.signed"; then
    ok "$(t "投票が完了しました" "Vote submitted")"
    echo -e "  $(t "提案" "Proposal") : ${action_id}"
    echo -e "  $(t "投票" "Vote    ") : ${vote_label}"
  else
    err "$(t "投票は完了していません（送信に失敗）。上記エラーを確認してください。" "Vote was NOT cast (submission failed). Check the error above.")"
  fi
  press_enter
}

# =============================================================================
#  メインメニュー
# =============================================================================

main_menu() {
  while true; do
    clear
    show_welcome
    show_header

    menu_select "$(t "メインメニュー" "Main Menu")" \
      "[1]  $(t "プール資金の管理"     "Manage pool funds")" \
      "[2]  $(t "プール設定の確認"     "Check pool config")" \
      "[3]  $(t "KES の更新をする"      "Rotate KES key")" \
      "[4]  $(t "プール情報を更新する"  "Update pool info")" \
      "[5]  $(t "DRep へ委任をする"     "Delegate to DRep")" \
      "[6]  $(t "ガバナンス投票をする"  "Governance vote")" \
      "[L]  $(t "言語: 日本語 → English" "Language: English → 日本語")" \
      "[q]  $(t "終了"                 "Quit")"
    local choice=$?

    case $choice in
      0) menu_wallet ;;
      1) menu_pool_check ;;
      2) menu_kes_update ;;
      3) menu_pool_update ;;
      4) menu_drep_delegate ;;
      5) menu_governance_vote ;;
      6) [[ "$CTOOL_LANG" == "en" ]] && CTOOL_LANG="ja" || CTOOL_LANG="en" ;;
      7|99)
        clear
        echo -e "\n  ${FG_YELLOW}☕️  $(t "またのご利用をお待ちしています。" "Thanks for using ctool. See you!")${NC}\n"
        exit 0
        ;;
    esac
  done
}

main_menu
