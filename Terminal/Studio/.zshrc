# An isolated, interactive zsh profile for Shurongo. No user dotfiles are modified.
unset HISTFILE
SAVEHIST=0
HISTSIZE=1500
setopt COMBINING_CHARS HIST_IGNORE_SPACE HIST_IGNORE_DUPS AUTO_CD
unsetopt PROMPT_SUBST PROMPT_BANG LIST_BEEP
typeset -gU path
path=($path /opt/homebrew/bin /usr/local/bin)
# Load the selection keymap before compinit registers its completion widgets.
bindkey -e
zmodload zsh/complist
# Only use the bundled index with the matching system zsh.
if [[ -f $ZDOTDIR/completions && ! -L $ZDOTDIR/completions ]] &&
    IFS= read -r _index < "$ZDOTDIR/completions" && [[ $_index == *"version: $ZSH_VERSION" ]]; then
  fpath=(/usr/share/zsh/$ZSH_VERSION/functions)
  autoload -Uz compinit
  compinit -C -d "$ZDOTDIR/completions" -D
else
  autoload -Uz compinit
  compinit -i -D
fi
unset _index ZDOTDIR
zstyle ':completion:*' menu yes select=2
zstyle ':completion:*' matcher-list '' 'm:{a-zA-Z}={A-Za-z}'
zstyle ':completion:*:descriptions' format '%F{cyan}%d%f'
zstyle ':completion:*' group-name ''
zstyle ':completion:*:default' list-colors 'ma=7'
bindkey '^I' complete-word
bindkey '^[[Z' reverse-menu-complete
bindkey -M menuselect '^I' menu-complete
bindkey -M menuselect '^[[Z' reverse-menu-complete
bindkey -M menuselect '^G' send-break

# Use the system Git completer (including refs and options). Add lightweight
# completions where system definitions are missing or would run project code.
_studio_project_scripts() {
  local file=$1 line name
  local -A meta
  local -a scripts
  [[ -f $file && ! -L $file ]] || return 1
  zmodload -F zsh/stat b:zstat || return 1
  zstat -H meta -- "$file" 2>/dev/null && (( meta[size] <= 524288 )) || return 1
  # Only simple, top-level names. Never interpret the values or source plugins.
  while IFS= read -r line; do
    [[ $line == $'\t<key>'*'</key>' ]] || continue
    name=${line[7,-7]}
    [[ $name == [a-zA-Z0-9_]* && $name != *[^a-zA-Z0-9:_.-]* ]] || continue
    (( ${#name} <= 80 )) && scripts+=("$name")
    (( ${#scripts} < 200 )) || break
  done < <(/usr/bin/plutil -extract scripts xml1 -o - "$file" 2>/dev/null)
  (( ${#scripts} )) && compadd -- "${scripts[@]}"
}
_studio_tool() {
  local cmd=${words[1]:t} sub=$words[2]
  local -a choices
  case $cmd:$CURRENT in
    npm:2) choices=(run test start install ci init uninstall update audit exec publish config help) ;;
    pnpm:2|yarn:2) choices=(run test start install add remove update init exec publish config help) ;;
    npm:3|pnpm:3|yarn:3)
      if [[ $sub == run || $sub == run-script ]]; then _studio_project_scripts package.json; return; fi ;;
    docker:2) choices=(build compose container context exec images info inspect logs network ps pull push restart run start stats stop version volume) ;;
    docker:3) [[ $sub == compose ]] && choices=(build config down exec images logs ls ps pull restart run start stop top up version) ;;
    kubectl:2) choices=(apply config describe diff exec explain get logs port-forward rollout top version) ;;
    kubectl:3) [[ $sub == (get|describe) ]] && choices=(deployments events ingress namespaces nodes pods services statefulsets) ;;
    php:2) [[ -f artisan ]] && choices=(artisan) ;;
    php:3) [[ $sub == artisan && -f artisan ]] && choices=(about cache:clear config:cache config:clear list make:controller make:model migrate migrate:status queue:work route:list serve test tinker view:clear) ;;
    artisan:2) choices=(about list migrate:status queue:work route:list serve test tinker) ;;
    swift:2) choices=(build package run test --version) ;;
    go:2) choices=(build env fmt get install list mod run test version vet) ;;
  esac
  if (( ${#choices} )); then
    compadd -- "${choices[@]}" && return 0
  fi
  if [[ $cmd == php ]]; then _php
  else _files
  fi
}
compdef _studio_tool docker kubectl npm pnpm yarn php artisan swift go

# Ctrl-X Ctrl-R opens a menu over this shell's own history. The query is
# literal, even for patterns. Selection replaces the draft without executing.
_studio_history() {
  emulate -L zsh
  zmodload zsh/parameter || return 1
  local needle=${(L)original} item rest letter
  local -a matches
  local -A seen
  local -i i j
  (( ${#needle} <= 96 )) || return 1
  for (( i=HISTCMD-1; i>0 && i>=HISTCMD-500; --i )); do
    item=${history[$i]}
    [[ -n $item && $item != [[:space:]]* && $item != *[[:cntrl:]]* && ${#item} -le 512 ]] || continue
    [[ -z ${seen[$item]} ]] || continue
    rest=${(L)item}
    for (( j=1; j<=${#needle}; ++j )); do
      letter=$needle[$j]
      [[ $rest == *"$letter"* ]] || break
      rest=${rest#*"$letter"}
    done
    (( j > ${#needle} )) || continue
    seen[$item]=1
    matches+=("$item")
    (( ${#matches} < 40 )) || break
  done
  (( ${#matches} )) || { _message 'No matches in recent history'; return 1; }
  compstate[insert]='menu:1'
  compstate[list]='list'
  compadd -U -Q -S '' -V recent -- "${matches[@]}"
}
zle -C _studio_history_menu complete-word _studio_history
_studio_fuzzy() {
  local original=$BUFFER MENUSELECT=1
  local -i position=$CURSOR
  BUFFER=''
  POSTDISPLAY=''
  zle _studio_history_menu
  if [[ -z $BUFFER ]]; then BUFFER=$original; CURSOR=$position; fi
}
zle -N _studio_fuzzy
bindkey '^X^R' _studio_fuzzy

# Search the full prefix before the cursor in this shell only. Handle both
# normal and application cursor sequences, including after leaving a TUI.
autoload -Uz up-line-or-beginning-search down-line-or-beginning-search
zle -N up-line-or-beginning-search
zle -N down-line-or-beginning-search
bindkey '^[[A' up-line-or-beginning-search
bindkey '^[OA' up-line-or-beginning-search
bindkey '^[[B' down-line-or-beginning-search
bindkey '^[OB' down-line-or-beginning-search
bindkey '^R' history-incremental-search-backward

# Default hints use only built-ins and project markers. Recent commands are
# opt-in, local to this zsh process and never loaded from a history file.
typeset -gi _studio_recent=0
if [[ $SHURONGO_SUGGEST == session ]] && zmodload zsh/parameter; then
  _studio_recent=1
fi
typeset -ga _studio_commands=(
  'git status' 'git switch ' 'git diff' 'git add ' 'git log --oneline' 'git branch'
  'git pull' 'git push' 'git commit ' 'git checkout ' 'git clone ' 'git fetch'
  'ls -la' 'cd ' 'mkdir -p ' 'pwd' 'clear' 'cat ' 'grep ' 'find ' 'tail -f '
  'ssh ' 'scp ' 'rsync ' 'curl ' 'python3 ' 'npm run ' 'npm install ' 'npm test'
  'docker ps' 'docker compose ' 'kubectl get ' 'brew install ' 'swift build' 'swift test'
  'aws s3 ls ' 'aws sts get-caller-identity' 'exit'
)
_studio_suggest() {
  POSTDISPLAY=''
  # The completion menu and history search own the display while active.
  [[ $KEYMAP != menuselect ]] && (( ! ISEARCHMATCH_ACTIVE )) || return 0
  region_highlight=()
  # Color a recognized first word. Never evaluate the command line.
  local verb=${BUFFER%%[[:space:]]*}
  if [[ -n $verb && $verb != *[^a-zA-Z0-9_.-]* ]] &&
     (( ${+commands[$verb]} || ${+builtins[$verb]} )); then
    region_highlight+=("0 ${#verb} fg=green")
  fi
  [[ -z $RBUFFER && ${#BUFFER} -ge 2 && ${#BUFFER} -le 40 ]] || return 0
  case $LASTWIDGET in *complete*|*completion*|*history*|*search*) return 0 ;; esac
  local candidate
  if (( _studio_recent && $+history )); then
    local -i i
    for (( i=HISTCMD-1; i>0 && i>=HISTCMD-50; --i )); do
      candidate=${history[$i]}
      [[ $candidate == "$BUFFER"?* && ${#candidate} -le 160 &&
         $candidate != [[:space:]]* && $candidate != *[[:cntrl:]]* ]] || continue
      POSTDISPLAY=${candidate[${#BUFFER}+1,-1]}
      region_highlight+=("${#BUFFER} ${#candidate} fg=8")
      return 0
    done
  fi
  for candidate in "${_studio_context[@]}" "${_studio_commands[@]}"; do
    if [[ $candidate == "$BUFFER"* && $candidate != "$BUFFER" ]]; then
      POSTDISPLAY=${candidate[${#BUFFER}+1,-1]}
      region_highlight+=("${#BUFFER} ${#candidate} fg=8")
      break
    fi
  done
  return 0
}
_studio_accept() {
  if [[ -n $POSTDISPLAY && -z $RBUFFER ]]; then
    LBUFFER+=$POSTDISPLAY
    POSTDISPLAY=''
  else
    zle forward-char
  fi
}
if [[ $SHURONGO_SUGGEST != off ]]; then
  zle -N zle-line-pre-redraw _studio_suggest
  zle -N _studio_accept
  bindkey '^[[C' _studio_accept
  bindkey '^[OC' _studio_accept
fi
unset SHURONGO_SUGGEST

# Read only a short, regular HEAD file. No command substitution from repository text.
_studio_branch() {
  local dir=$PWD ref
  while [[ $dir != / ]]; do
    if [[ -e $dir/.git ]]; then
      [[ -f $dir/.git/HEAD && ! -L $dir/.git/HEAD ]] || return
      IFS= read -r -k 256 -u 0 ref < "$dir/.git/HEAD" 2>/dev/null
      ref=${ref%%$'\n'*}
      if [[ $ref == 'ref: refs/heads/'* ]]; then
        ref=${ref#'ref: refs/heads/'}
      elif [[ ${#ref} -ge 40 && $ref != *[^0-9a-f]* ]]; then
        ref=${ref[1,8]}
      else
        return
      fi
      [[ $ref != *[[:cntrl:]]* ]] || return
      _studio_ref=${ref[1,30]//\%/%%}
      return
    fi
    dir=${dir:h}
  done
}
typeset -g _studio_style=$SHURONGO_PROMPT
unset SHURONGO_PROMPT
zmodload zsh/datetime
typeset -gF _studio_started=-1
typeset -ga _studio_context
preexec() { _studio_started=$EPOCHREALTIME; printf '\033]133;C\007' }
precmd() {
  local code=$? elapsed _studio_ref=''
  (( _studio_started >= 0 )) && printf '\033]133;D;%d\007' "$code"
  _studio_context=()
  [[ -f Package.swift ]] && _studio_context+=('swift test' 'swift build')
  [[ -f package.json ]] && _studio_context+=('npm run ' 'npm test')
  [[ -f artisan ]] && _studio_context+=('php artisan ' 'php artisan route:list' 'php artisan migrate:status')
  [[ -f Dockerfile ]] && _studio_context+=('docker build ' 'docker images')
  [[ -f go.mod ]] && _studio_context+=('go test ./...' 'go build ./...')
  [[ -f pyproject.toml ]] && _studio_context+=('python3 -m pytest')
  [[ -f compose.yaml || -f docker-compose.yml ]] && _studio_context+=('docker compose ps')
  local detail='' arrow='%F{green}❯%f'
  if (( code )); then
    detail="  %F{red}exit $code%f"
    arrow='%F{red}❯%f'
  fi
  if (( _studio_started >= 0 )); then
    local -F duration=$(( EPOCHREALTIME - _studio_started ))
    if (( duration < 0.001 )); then
      elapsed="<1ms"
    elif (( duration < 1 )); then
      printf -v elapsed '%dms' $(( duration * 1000 ))
    else
      printf -v elapsed '%.1fs' $duration
    fi
    (( code )) || detail="  %F{green}✓%f"
    detail+="  %F{8}${elapsed}%f"
  fi
  _studio_started=-1
  if [[ $_studio_style == compact ]]; then
    PROMPT="${detail:+$detail }$arrow "
  else
    _studio_branch
    local branch=''
    [[ -n $_studio_ref ]] && branch="  %F{green}git:$_studio_ref%f"
    PROMPT="%B%F{blue}%2~%f%b$branch$detail"$'\n'"$arrow "
  fi
  PROMPT=$'%{\e]133;A\a%}'"$PROMPT"$'%{\e]133;B\a%}'
  return 0
}
