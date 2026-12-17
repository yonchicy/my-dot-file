#!/bin/sh
# Claude Code statusline 脚本
# 从 stdin 读取 Claude Code 推送的 JSON,输出一行终端底部状态信息

input=$(cat)

if command -v jq >/dev/null 2>&1; then
  model=$(printf '%s' "$input" | jq -r '.model.display_name // empty' 2>/dev/null)
  dir=$(printf '%s' "$input" | jq -r '(.cwd // .workspace.current_dir // "") | split("/") | last // empty' 2>/dev/null)
  branch=$(printf '%s' "$input" | jq -r '.git_branch // empty' 2>/dev/null)
  dirty=$(printf '%s' "$input" | jq -r '
    .git_status
    | if type == "number" then .
      elif type == "object" then (.files_changed // .changed // .dirty_count // .count // 0)
      else 0 end' 2>/dev/null)
  perm=$(printf '%s' "$input" | jq -r '.permission.mode // empty' 2>/dev/null)
  vmode=$(printf '%s' "$input" | jq -r '.mode // .vim.mode // empty' 2>/dev/null)
  ctx=$(printf '%s' "$input" | jq -r '.context_window.remaining_percentage // empty' 2>/dev/null)
  tin=$(printf '%s' "$input" | jq -r '.context_window.total_input_tokens // empty' 2>/dev/null)
  tout=$(printf '%s' "$input" | jq -r '.context_window.total_output_tokens // empty' 2>/dev/null)
  cost=$(printf '%s' "$input" | jq -r '
    [.cost, .total_cost, .session_cost,
     (.usage | if type == "object" then .cost // empty else empty end),
     (.context_window | if type == "object" then .cost // empty else empty end)]
    | map(select(type == "number")) | .[0] // empty' 2>/dev/null)
  tpath=$(printf '%s' "$input" | jq -r '.transcript_path // empty' 2>/dev/null)
  prnum=$(printf '%s' "$input" | jq -r '.pr.number // empty' 2>/dev/null)
else
  # jq 缺失时的极简 fallback(仅取最核心两项)
  model=$(printf '%s' "$input" | sed -n 's/.*"display_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1)
  branch=$(printf '%s' "$input" | sed -n 's/.*"git_branch"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1)
  dirty=0; perm=''; vmode=''; ctx=''; prnum=''; tin=''; tout=''; cost=''; tpath=''
fi

# Claude Code 推送的 JSON 通常不含 git_branch 字段,此时直接从工作区 git 仓库获取当前分支
if [ -z "$branch" ]; then
  if command -v jq >/dev/null 2>&1; then
    wd=$(printf '%s' "$input" | jq -r '.cwd // .workspace.current_dir // empty' 2>/dev/null)
  else
    wd=$(printf '%s' "$input" | sed -n 's/.*"cwd"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1)
  fi
  if [ -n "$wd" ]; then
    branch=$(git -C "$wd" branch --show-current 2>/dev/null)
    if [ -z "$branch" ]; then
      # detached HEAD 时显示短 commit hash,非 git 仓库则保持为空
      h=$(git -C "$wd" rev-parse --short HEAD 2>/dev/null) && branch="(HEAD $h)"
    fi
  fi
fi

[ -z "$dirty" ] && dirty=0
case "$dirty" in *[!0-9]*) dirty=0;; esac
# remaining_percentage 是剩余量,显示时换算成已用百分比
[ -n "$ctx" ] && ctx=$(awk -v r="$ctx" 'BEGIN { printf "%.0f", 100 - r }' 2>/dev/null)

# 输入 JSON 若无花费字段,则从会话 transcript 中累加 costUSD
if [ -z "$cost" ] && [ -n "$tpath" ] && [ -f "$tpath" ]; then
  cost=$(awk -F '"costUSD"' '
    { for (i = 2; i <= NF; i++) {
        v = $i; sub(/^[^0-9.]*/, "", v); sub(/[^0-9.].*/, "", v)
        if (v != "") sum += v
      }
    }
    END { printf "%.4f", sum }' "$tpath" 2>/dev/null)
  [ "$cost" = "0.0000" ] && cost=''
fi

# 权限模式 -> 中文
case "$perm" in
  acceptEdits)       perm='自动接受';;
  bypassPermissions) perm='免确认';;
  plan)              perm='计划';;
  '')                perm='';;
  *)                 perm='默认';;
esac

# vim 模式 -> 中文缩写
case "$vmode" in
  INSERT)  vm='插';;
  NORMAL)  vm='普';;
  *LINE*)  vm='可视行';;
  VISUAL*) vm='可视';;
  '')      vm='';;
  *)       vm='其他';;
esac

# token 数人性化:千级显示 k,百万级显示 m(如 12.3k、1.5m)
fmt_tok() {
  n=$1
  case "$n" in ''|*[!0-9]*) return;; esac
  if   [ "$n" -ge 1000000 ]; then
    awk -v n="$n" 'BEGIN { v = n / 1000000; printf (v == int(v) ? "%.0fm" : "%.1fm"), v }'
  elif [ "$n" -ge 1000 ]; then
    awk -v n="$n" 'BEGIN { v = n / 1000;     printf (v == int(v) ? "%.0fk" : "%.1fk"), v }'
  else
    printf '%s' "$n"
  fi
}

# ANSI 颜色(状态行整体被终端调暗,故关键项用亮色/粗体突出)
R='\033[31m'; G='\033[32m'; Y='\033[33m'
C='\033[36m'; M='\033[35m'; D='\033[2m'
B='\033[1m';  X='\033[0m'
out=''

[ -n "$model" ] && out="${out}${G}${B}${model}${X} "      # 模型(绿加粗)
[ -n "$dir" ]   && out="${out}${D}${dir}${X} "            # 当前目录名(暗)
if [ -n "$branch" ]; then                                  # git 分支 + 脏文件数
  out="${out}${Y}${branch}${X}"
  [ "$dirty" -gt 0 ] && out="${out}${R}*${dirty}${X}"
  out="${out} "
fi
[ -n "$prnum" ] && out="${out}${M}#${prnum}${X} "          # PR 号(紫)
[ -n "$ctx" ]   && out="${out}${D}[ctx used: ${ctx}%]${X} " # 上下文已用(暗)
if [ -n "$tin$tout" ]; then                                # 输入/输出 token 用量(暗)
  tok=''
  [ -n "$tin" ]  && tok="${tok}输入 $(fmt_tok "$tin")"
  [ -n "$tout" ] && tok="${tok}${tok:+ / }输出 $(fmt_tok "$tout")"
  out="${out}${D}${tok}${X} "
fi
[ -n "$cost" ]  && out="${out}${M}花费 \$$(printf '%.2f' "$cost")${X} "   # 累计花费(紫)
[ -n "$perm" ]  && out="${out}${M}权限:${perm}${X} "       # 权限模式(紫)
[ -n "$vm" ]    && out="${out}${C}vim:${vm}${X} "          # vim 模式(青)

printf '%b\n' "$out"
