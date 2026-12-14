#!/usr/bin/env bash
# ------------------------------------------------------------
# File: update.sh
# ------------------------------------------------------------
maths_dir="$(dirname $0)/lib"
maths_src="${MATHS_HELPER_DIR:-$HOME/projects/maths-helper}/maths.sh"
[[ ! -f "$maths_src" && -f "$HOME/.maths-helper/maths.sh" ]] && maths_src="$HOME/.maths-helper/maths.sh"
# -- update the maths.sh lib    
if [[ -f "$maths_src" ]]; then
    cp "$maths_src" "$maths_dir"
    echo "#updated $(date +'%Y-%m-%d %H:%M:%S')" | tee -a "$maths_dir/maths.sh"    
    echo "maths.sh updated"    
else
    echo "maths.th not found"
    source $HOME/.bashrc &&
    gclone mhp &&
    g -sim--update &&
    echo "simulator's maths lib updated"    
fi

