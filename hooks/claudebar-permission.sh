#!/bin/sh
# Touchbar Claude: answer Claude Code's permission prompts on the Touch Bar.
# Claude Code runs this as a PermissionRequest hook. It only does anything while the app is
# running with "Answer permission prompts on the Touch Bar" switched on (the app keeps
# approvals/enabled fresh). Otherwise it exits straight away and Claude Code asks you as usual.
# If you don't answer on the Touch Bar in time, it also exits without a decision.
# Must print nothing except the decision JSON.

dir="$HOME/.claude/claudebar/approvals"
input=$(cat)
on="$dir/enabled"
[ -f "$on" ] || exit 0
now=$(date +%s)
[ $((now - $(stat -f %m "$on" 2>/dev/null || echo 0))) -le 3 ] || exit 0

field() {
  v=$(printf '%s' "$input" | plutil -extract "$1" raw -o - - 2>/dev/null) || return 0
  case "$v" in *"Could not extract"*) ;; *) printf '%s' "$v" ;; esac
}
sid=$(field session_id | tr -cd 'A-Za-z0-9_-')
tool=$(field tool_name | tr -cd 'A-Za-z0-9_.-')
summary=$(field tool_input.command)
[ -z "$summary" ] && summary=$(field tool_input.file_path)
[ -z "$summary" ] && summary=$(field tool_input.url)
[ -z "$summary" ] && summary=$(field tool_input.pattern)
summary=$(printf '%s' "$summary" | tr '\n\t' '  ' | cut -c1-160)

# Show "Needs you" right away (Claude Code's own notification only comes after ~6 s).
printf '%s' "$input" | "$HOME/.claude/claudebar/claudebar-hook.sh" waiting >/dev/null 2>&1

id="${sid:-default}-$now-$$"
req="$dir/request-$id"
ans="$dir/answer-$id"
sug="$dir/suggest-$id"
# Claude Code's suggested "always allow" rule, for the Touch Bar's Always button. The app only
# passes back "addRules ... allow" entries from it.
printf '%s' "$input" | plutil -extract permission_suggestions json -o - - > "$sug" 2>/dev/null || rm -f "$sug"
printf '%s\n%s\n%s\n' "$sid" "$tool" "$summary" > "$req.tmp" && mv -f "$req.tmp" "$req"

wait=$(cat "$dir/wait" 2>/dev/null | tr -cd '0-9')
[ -z "$wait" ] && wait=20
answer=""
i=0
state="$HOME/.claude/claudebar/sessions/${sid:-default}"
while [ $i -lt $((wait * 5)) ]; do
  if [ -f "$ans" ]; then answer=$(head -n 1 "$ans"); rules=$(tail -n +2 "$ans"); break; fi
  # Answered in Claude Code itself (the session moved on), or Claude Code quit: stop waiting.
  if [ $i -ge 5 ]; then
    read -r st _rest < "$state" 2>/dev/null
    [ "$st" = "waiting" ] || break
    kill -0 "$PPID" 2>/dev/null || break
  fi
  sleep 0.2
  i=$((i + 1))
done
rm -f "$req" "$ans" "$sug"

case "$answer" in
  always)
    printf '{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow","updatedPermissions":%s}}}\n' "${rules:-[]}" ;;
  allow)
    printf '{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}\n' ;;
  deny)
    printf '{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"deny","message":"Denied from the Touch Bar"}}}\n' ;;
esac
exit 0
