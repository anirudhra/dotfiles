# .bashrc

# Source global definitions
if [ -f /etc/bashrc ]; then
  . /etc/bashrc
fi

# User specific environment
if ! [[ "$PATH" =~ "$HOME/.local/bin:$HOME/bin:" ]]; then
  PATH="$HOME/.local/bin:$HOME/bin:$PATH"
fi

# Uncomment the following line if you don't like systemctl's auto-paging feature:
# export SYSTEMD_PAGER=

# User specific aliases and functions
if [ -d ~/.bashrc.d ]; then
  for rc in ~/.bashrc.d/*; do
    if [ -f "$rc" ]; then
      . "$rc"
    fi
  done
fi
unset rc

source "${HOME}/.profile"
command -v zoxide &>/dev/null && eval "$(zoxide init bash)"
[ -f ~/.prompt ] && . ~/.prompt
# Omarchy CLI tab-completion (no-op on non-Omarchy distros)
[ -r /usr/share/omarchy/default/bash/completions ] && . /usr/share/omarchy/default/bash/completions

