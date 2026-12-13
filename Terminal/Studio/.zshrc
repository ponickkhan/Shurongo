# An isolated, interactive zsh profile for Shurongo. No user dotfiles are modified.
unset HISTFILE
SAVEHIST=0
HISTSIZE=1500
setopt HIST_IGNORE_SPACE HIST_IGNORE_DUPS AUTO_CD
unsetopt PROMPT_SUBST PROMPT_BANG
typeset -gU path
path=($path /opt/homebrew/bin /usr/local/bin)
autoload -Uz compinit
compinit -i -D
unset ZDOTDIR
zstyle ':completion:*' menu select
zstyle ':completion:*' matcher-list '' 'm:{a-zA-Z}={A-Za-z}'
zstyle ':completion:*:descriptions' format '%F{cyan}%d%f'
bindkey -e
bindkey '^I' expand-or-complete
bindkey '^[[A' up-line-or-search
bindkey '^[[B' down-line-or-search

# Only suggest from this fixed list. Never read shell history, command output or the clipboard.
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
  region_highlight=()
  [[ -z $RBUFFER && ${#BUFFER} -ge 2 && ${#BUFFER} -le 40 && $KEYMAP != menuselect ]] || return 0
  local candidate
  for candidate in "${_studio_commands[@]}"; do
    if [[ $candidate == "$BUFFER"* && $candidate != "$BUFFER" ]]; then
      POSTDISPLAY=${candidate[${#BUFFER}+1,-1]}
      region_highlight=("${#BUFFER} ${#candidate} fg=8")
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
typeset -gi _studio_started=-1
preexec() { _studio_started=$SECONDS }
precmd() {
  local code=$? elapsed=$((SECONDS-_studio_started)) _studio_ref=''
  local detail='' arrow='%F{green}❯%f'
  if (( code )); then
    detail="  %F{red}exit $code%f"
    arrow='%F{red}❯%f'
  fi
  if (( _studio_started >= 0 && elapsed >= 2 )); then
    detail+="  %F{yellow}${elapsed}s%f"
  fi
  _studio_started=-1
  if [[ $_studio_style == compact ]]; then
    PROMPT="%F{blue}%1~%f$detail $arrow "
  else
    _studio_branch
    local branch=''
    [[ -n $_studio_ref ]] && branch="  %F{green}git:$_studio_ref%f"
    PROMPT="%B%F{blue}%2~%f%b$branch$detail"$'\n'"$arrow "
  fi
  return 0
}
