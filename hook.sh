# shellcheck shell=bash

# this hook allows specifying extensions that should be (ephemerally) installed
# for any ambient vscode install. it does this by wrapping the ambient vscode
# executable to make it use a synthetic profile containing the extensions
# specified in `vscodeExtensions`.
#
# extensions are specifically targeted because settings, debugger profiles, and
# tasks can already be scoped to a specific workspace, but not the extensions
# they configure or depend on.
# if you need to configure settings or tasks for a workspace, you can already
# do that by putting regular files in `.vscode/`. if you need them to, for
# example, contain references to stuff from the nix store, you can generate
# these files "on the fly" with mkShell's `shellHook` argument.
#
# an explicit goal of this hook is to avoid forcing the user to add vscode
# to the devshell, so that it doesn't bloat up the closure size for those
# who don't use vscode. for now the _extensions_ are added to the closure, but
# since they are generally just balls of javascript, they don't tend to weigh
# quite as much and generally have no dependencies.
# hopefully this restriction explains some of the weird choices i have made
# (such as writing most of this in bash instead of nix...)

# for the nix3 `nix develop/shell` commands run the stdenv setup in a proper
# *derivation* first, and then collect the final values of all environment
# variables, and *then* opens a shell with those vars set to the same values
# via a synthesized `.bashrc`.
# this means that, when this setup-hook is run, it's only inside a derivation,
# not during shell initialisation, so e.g. $TMPDIR is just /build, we don't
# have any network access, etc.
# thus, we need to schedule our code to be run during the `shellHook` instead,
# which is the only thing that's actually run during the final shell's init.
#
# shit sucks
shellHook="vscodeExtHook; ${shellHook:-}"

vscodeExtHook() {
    main() {
        # if the user requests we don't add vscode extensions, we can just set the list to empty,
        # to ensure that we still initialise the synthesized extension directory etc.
        if (( ${dontAddVscodeExtensions:-0} )); then
            vscodeExtensions=
        fi

        generateExtensionsFor "vscode"      # vscode uses ~/.vscode
        generateExtensionsFor "vscode-oss"  # vscodium uses ~/.vscode-oss

        # this is so dumb...
        # vscode tries to reuse the same extension host if two instances have the same
        # profile, even if they don't have the same extension dir.
        # to "fool" it into working correctly (i.e. starting a new extension host), we
        # have to "create a new profile" and start it using that; thankfully, vscode is
        # dumb enough to not see through symbolic links, so it's enough to just link to
        # the original profile, which has the advantage of making sure global changes
        # the user made in the wrapped vscode are persisted to their actual profile
        # 5. create link to default vscode user-data-dir
        local old_data_dir="${XDG_CONFIG_HOME:-${HOME:-~}/.config}/Code"
        local new_data_dir="${TMPDIR:-$TMP}/Code"
        if ! [[ -e "$new_data_dir" ]]; then
            ln --no-target-directory --symbolic "$old_data_dir" "$new_data_dir" || true
        fi
    }

    # $1: variant name "either 'vscode' or 'vscode-oss'"
    generateExtensionsFor() {
        local ext ext_dir ext_name
        local variant="$1"

        # if there are no vscodeExtensions specified (and dontAddVscodeExtensions isn't set)
        if [[ -z "${vscodeExtensions:-}" ]] && ! (( ${dontAddVscodeExtensions:-0} )); then
            # shellcheck disable=SC2016 # those are markdown-style backticks, not a subshell
            echo -e '\e[1;33mWARN\e[0;33m[vscode-ext-hook]\e[0m: vscode-ext-hook used, but `vscodeExtensions` was empty or unset'

            # instead of exiting, we still keep going (with an empty vscodeExtensions),
            # so that the extension folder gets created
            vscodeExtensions=
        fi

        # 1. create a temp folder and start adding base user extensions to it
        ext_dir="${TMPDIR:-$TMP}/$variant-extensions"
        mkdir -p -- "$ext_dir"

        for ext in "$HOME/.$variant/extensions/"*; do
            ext_name="$(stripVersion "$(basename "$ext")")"
            # don't copy the old extensions.json file
            if [[ "$ext_name" = "extensions.json" ]]; then
                continue
            fi

            # if we've already installed an extension with that name,
            # that means the user has a somewhat broken setup with duplicate
            # extensions... just silently skip installing them
            if [[ -e "$ext_dir/$ext_name" ]]; then
                continue
            fi

            ln -s -- "$ext" "$ext_dir/$ext_name"
            _generateIndividualVscodeExtManifest "$ext_dir/$ext_name" \
                > "$ext_dir/$ext_name.manifest.json" \
            || echo -e "\e[1;33mWARN\e[0;33m[vscode-ext-hook]\e[0m: couldn't parse package.json of user-installed extension \e[1m'$ext_name'\e[0m (is it corrupted?), skipping" >&2
        done

        # 2. put all the extensions from `$vscodeExtensions` into the temp folder,
        #    overwriting base ones if they already exist

        # note: unfortunately, mkShell does not have structuredAttrs by default,
        #       so if `__structuredAttrs` is not set, we need to wordsplit ourselves
        if (( ! ${__structuredAttrs:-0} )); then
            read -ra vscodeExtensions <<< "$vscodeExtensions"
        fi

        for ext in "${vscodeExtensions[@]}"; do
            # ugly workaround for bash not expanding globs when expected
            ext_=("$ext/share/vscode/extensions/"*)
            ext="${ext_[0]}"

            ext_name="$(stripVersion "$(basename "$ext")")"

            _installVscodeExtension "$ext" "$ext_dir/$ext_name" || continue
        done

        # 3. generate the `extensions.json` file
        _generateGlobalVscodeExtManifest "$ext_dir"

        # 4. cleanup temporary manifests
        # rm "$ext_dir"/*.manifest.json
    }

    # $1: original extension directory (i.e. nix store directory)
    # $2: destination dir ($ext_dir/$ext_name)
    _installVscodeExtension() {
        src_dir="$1"
        dst_dir="$2"

        # if the extension already exists _and_ it isn't equivalent, then warn the user
        if [[ -e "$dst_dir" ]]; then
            # if it's just this exact build of this exact extension, no need to warn, since it is perfectly equivalent
            if [[ "$(realpath "$dst_dir")" == "$(realpath "$src_dir")" ]]; then
                return
            fi

            # warn the user it'll be overwritten, and the delete the symbolic link
            echo -e "\e[1;33mWARN\e[22m[vscode-ext-hook]\e[0m: in this shell, the nix-shell-provided extension \e[1m'$(basename "$dst_dir")'\e[0m will take precedence over user-installed version" >&2
            rm "$dst_dir"
        fi

        # link the original extension's directory into
        ln --no-target-directory --force --symbolic -- "$src_dir" "$dst_dir"
        _generateIndividualVscodeExtManifest "$dst_dir" \
            > "$dst_dir.manifest.json"
    }
    # ! if this name is ever changed, also update `install-ext.sh`
    export -f _installVscodeExtension

    # $1: extension directory
    _generateIndividualVscodeExtManifest() {
        jq '(.publisher + "." + .name) as $extid |
            {
                identifier: {
                    id: $extid,
                    uuid: ""
                },

                version: .version,

                relativeLocation: "'"$(basename "$1")"'",

                location: {
                    "$mid": 1,
                    fsPath: "'"$1"'",
                    path: "'"$1"'",
                    scheme: "file",
                },

                metadata: {
                    id: "",
                    publisherId: "",
                    publisherDisplayName: .publisher,
                    targetPlatform: "undefined",
                    isApplicationScoped: false,
                    updated: false,
                    isPreReleaseVersion: false,
                    installedTimestamp: 0,
                    preRelease: 0
                }
            }
        ' "${1}/package.json"
    }
    export -f _generateIndividualVscodeExtManifest

    # $1: directory containing all extension manifests
    _generateGlobalVscodeExtManifest() {
        jq '.' \
            --slurp "$1"/*.manifest.json \
        > "$1/extensions.json" < /dev/null # </dev/null to ensure we don't read anything if the glob expands to nothing
    }
    export -f _generateGlobalVscodeExtManifest

    # this removes the version number and build info (e.g. platform), so that
    # overwriting works correctly (e.g. we don't end up with foo-0.2 from the
    # user and foo-0.3 from the shell)
    stripVersion() {
        local ext_name
        ext_name="$(basename -- "$1")"
        echo "${ext_name%%-[0-9]*}"
    }

    # (easiest way to set options and have them unset on exit is just to use a subshell :p)
    # 'nullglob' ensures that globs expand to nothing if there are no matches, instead of
    # just being treated as verbatim strings
    (shopt -s nullglob; main)
}
