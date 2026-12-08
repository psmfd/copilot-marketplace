"""Identify Git and GitHub CLI writes in literal shell commands without running them."""

import os
import re
import shlex
import sys

# Keep quoted separators as arguments. Newlines and unquoted control operators
# terminate a command. This is a lexer for literal commands, not a shell.
# A substitution can use this grammar for one inspectable, literal read.
SUB_BODY = r"""[^()\n'"\x60\\;&|<>$]+"""
SUB_PATTERN = rf"\$\({SUB_BODY}\)|\x60{SUB_BODY}\x60"
SUBSTITUTION = re.compile(SUB_PATTERN)
UNRESOLVED_VALUE = "$<shell-expansion>"
TOKEN = re.compile(
    r"""(?P<redirect>[0-9]*(?:&>>|&>|<<<|<<-?|>>|<>|>&|<&|>\||[<>]))|"""
    r"""(?P<newline>\n)|(?P<separator>[;&|()]+)|(?P<comment>\#[^\n]*)|"""
    r"""(?P<space>[ \t]+)|(?P<word>(?:"""
    + SUB_PATTERN
    + r"""|[^\s;&|()<>'"\x60\\$]+|\$(?!\()|\\.|'[^']*'|"(?:[^"\\]|\\.)*")+)""",
    re.DOTALL,
)
HEREDOC_WORD = r"\$?[A-Za-z0-9_.-]+"
HEREDOC_DELIMITER = re.compile(
    rf"""(?P<plain>{HEREDOC_WORD})|'(?P<single>{HEREDOC_WORD})'|"(?:{HEREDOC_WORD})"|\\(?:{HEREDOC_WORD})"""
)
ASSIGNMENT = re.compile(r"[A-Za-z_][A-Za-z_0-9]*=")
READ_ONLY_GH = {
    "alias": "list",
    "auth": "status",
    "cache": "list",
    "extension": "browse list search",
    "gist": "list view",
    "issue": "list status view",
    "label": "list",
    "org": "list",
    "pr": "checks diff list status view",
    "project": "field-list item-list list view",
    "release": "download list verify verify-asset view",
    "repo": "clone gitignore license list view",
    "ruleset": "list view",
    "run": "download list view watch",
    "search": "code commits issues prs repos",
    "secret": "list",
    "variable": "get list",
    "workflow": "list view",
}
GIT_LOCATION_OPTIONS = {"--git-dir", "--work-tree", "--namespace"}
GIT_LOCATION_ENV = {"GIT_DIR", "GIT_WORK_TREE", "GIT_NAMESPACE", "GIT_COMMON_DIR"}
GH_LOCATION_ENV = {"GH_REPO", "GH_HOST"}
AUTH_ENV = {"GH_TOKEN", "GITHUB_TOKEN", "GH_CONFIG_DIR", "HOME", "XDG_CONFIG_HOME"}
GH_REPOSITORY = re.compile(
    r"(?:github\.com/)?([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)", re.IGNORECASE
)
REPO_WRITES = {
    "cache": "delete",
    "issue": "close comment create delete edit lock pin reopen unlock unpin",
    "label": "create delete edit",
    "pr": "close comment create edit lock merge ready reopen revert review unlock update-branch",
    "release": "create delete delete-asset edit upload",
    "run": "cancel delete rerun",
    "workflow": "disable enable run",
}
SELECTOR_URL = re.compile(
    r"https://github\.com/([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)/(issues|pull)/[0-9]+/?",
    re.IGNORECASE,
)
API_REPOSITORY = re.compile(
    r"/?repos/([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)(?:/[A-Za-z0-9_.-]+)*/?"
)
SHELL_DIRECTORY_COMMANDS = {"cd", "pushd", "popd"}
GIT_VALUE_OPTIONS = {
    "-C",
    "-c",
    "--git-dir",
    "--work-tree",
    "--namespace",
    "--config-env",
    "--super-prefix",
    "--attr-source",
}
GH_REPO_OPTIONS = {"-R", "--repo"}
GH_WRITE_VALUES = GH_REPO_OPTIONS | set(
    [
        "--assignee",
        "-A",
        "--author-email",
        "-b",
        "--body",
        "-B",
        "--base",
        "-F",
        "--body-file",
        "-H",
        "--head",
        "-l",
        "--label",
        "--project",
        "--reviewer",
        "-t",
        "--title",
        "-T",
        "--template",
        "-w",
        "--workflow",
        "--match-head-commit",
        "--add-assignee",
        "--add-label",
        "--add-project",
        "--add-reviewer",
        "--attach",
        "--branch",
        "--color",
        "--description",
        "--discussion-category",
        "--field",
        "--key",
        "--milestone",
        "--msg",
        "--notes",
        "--notes-file",
        "--notes-start-tag",
        "--reason",
        "--ref",
        "--remove-assignee",
        "--remove-label",
        "--remove-project",
        "--remove-reviewer",
        "--subject",
        "--target",
    ]
)
GH_WRITE_SWITCHES = set(
    [
        "--admin",
        "--all",
        "--allow-maintainer-edit",
        "--approve",
        "--auto",
        "--clobber",
        "--create-if-none",
        "--delete-branch",
        "--disable-auto",
        "--draft",
        "--edit-last",
        "--fail-on-no-commits",
        "--fill",
        "--fill-first",
        "--fill-verbose",
        "--generate-notes",
        "--latest",
        "--merge",
        "--no-maintainer-edit",
        "--prerelease",
        "--rebase",
        "--request-changes",
        "--squash",
        "--undo",
        "--verify-tag",
        "--yes",
    ]
)
# A few options are reused with different types. Keep those declarations
# keyed by the command that defines them.
GH_CONTEXT_OPTIONS = {
    ("cache", "delete"): ("-r", "-a"),
    ("issue", "close"): ("-c -r --comment", ""),
    ("issue", "create"): ("-a -m -p", ""),
    ("issue", "edit"): ("-m", ""),
    ("issue", "lock"): ("-r", ""),
    ("issue", "reopen"): ("-c --comment", ""),
    ("label", "create"): ("-c -d", ""),
    ("label", "edit"): ("-c -d", ""),
    ("pr", "close"): ("-c --comment", "-d"),
    ("pr", "create"): ("-a -m -p -r", "-d"),
    ("pr", "edit"): ("-m", ""),
    ("pr", "lock"): ("-r", ""),
    ("pr", "merge"): ("", "-d -m -r -s"),
    ("pr", "reopen"): ("-c --comment", ""),
    ("pr", "revert"): ("", "-d"),
    ("pr", "review"): ("", "-a -c -r --comment"),
    ("release", "create"): ("-n", "-d -p"),
    ("run", "rerun"): ("", "-d"),
    ("workflow", "run"): ("-r", ""),
}
GIT_REMOTE_MUTATORS = {
    "add",
    "remove",
    "rm",
    "rename",
    "set-url",
    "set-head",
    "set-branches",
}

SHELL_PREFIXES = {"!", "{", "if", "then", "elif", "else", "while", "until", "do"}
SIMPLE_WRAPPERS = {"command", "exec", "nohup", "time", "sudo"}
API_BODY_OPTIONS = {"--input", "-F", "--field", "-f", "--raw-field"}
API_METHOD_OPTIONS = {"-X", "--method"}
API_VALUE_OPTIONS = (
    API_BODY_OPTIONS
    | API_METHOD_OPTIONS
    | {
        "-H",
        "--header",
        "--hostname",
        "--cache",
        "-p",
        "--preview",
        "-q",
        "--jq",
        "-t",
        "--template",
    }
)


def inspect_substitution(raw, index):
    match = SUBSTITUTION.match(raw, index)
    if not match:
        raise ValueError("unsupported command substitution")
    text = match[0]
    words = shlex.split(text[2:-1] if text.startswith("$(") else text[1:-1])
    if not words:
        raise ValueError("missing substitution executable")
    executable = words[0]
    if executable not in {"date", "git", "gh", "pwd", "uname"}:
        raise ValueError("unsupported substitution executable")
    if executable == "git":
        verb, _ = leading_options(words, 1, GIT_VALUE_OPTIONS)
        if verb >= len(words) or words[verb] not in {"log", "rev-parse", "status"}:
            raise ValueError("unsupported Git operation inside substitution")
    elif executable == "gh" and gh_writes(words[1:]):
        raise ValueError("write inside command substitution")
    return match.end()


def checked_word(raw):
    """Decode a word while treating verified read substitutions as opaque."""
    quote = None
    index = 0
    start = 0
    parts = []
    while index < len(raw):
        char = raw[index]
        if quote == "'":
            if char == quote:
                quote = None
        elif char == "\\":
            index += 1
        elif char == chr(96) or raw.startswith("$(", index):
            parts.extend((raw[start:index], UNRESOLVED_VALUE))
            index = inspect_substitution(raw, index)
            start = index
            continue
        elif quote is None and raw[index : index + 2] in ("$'", '$"'):
            raise ValueError("unsupported shell quoting")
        elif (
            (
                char == "$"
                and index + 1 < len(raw)
                and re.match(r"[A-Za-z0-9_{@*#?$!\-]", raw[index + 1])
            )
            or quote is None
            and (char in "*?" or char == "[" and "]" in raw[index + 1 :])
        ):
            parts.extend((raw[start:index], UNRESOLVED_VALUE))
            start = index + 1
        elif char == quote:
            quote = None
        elif quote is None and char in "'\"":
            quote = char
        index += 1
    parts.append(raw[start:])
    return shlex.split("".join(parts))[0]


def skip_heredoc(source, offset, delimiter, strip_tabs, quoted):
    while offset < len(source):
        end = source.find("\n", offset)
        line = source[offset:] if end == -1 else source[offset:end]
        offset = len(source) if end == -1 else end + 1
        if (line.lstrip("\t") if strip_tabs else line) == delimiter:
            return offset
        if not quoted:
            # Unquoted here-documents expand substitutions, even on lines
            # that contain literal quote characters.
            verified_until = 0
            for marker in re.finditer(r"\\.|[$]\(|\x60", line):
                if marker.start() >= verified_until and not marker[0].startswith("\\"):
                    verified_until = inspect_substitution(line, marker.start())
    raise ValueError("unterminated here-document")


def join_shell_lines(source):
    """Join escaped newlines in command text while leaving comments and data intact."""
    if "\\\n" not in source:
        return source
    output = []
    index = 0
    quote = None
    word_start = True
    while index < len(source):
        char = source[index]
        if quote is None and word_start and char == "#":
            end = source.find("\n", index)
            if end == -1:
                return "".join(output) + source[index:]
            output.append(source[index:end])
            index = end
            continue
        if (
            quote is None
            and source.startswith("<<", index)
            and not source.startswith("<<<", index)
            and (index == 0 or source[index - 1] != "<")
        ):
            raise ValueError("continuation with a here-document")
        if char == "\\" and quote != "'" and index + 1 < len(source):
            escaped = source[index + 1]
            if escaped != "\n":
                output.append(source[index : index + 2])
                word_start = False
            index += 2
            continue
        if char == quote:
            quote = None
            word_start = False
        elif quote is None:
            if char in "'\"":
                quote = char
            word_start = char in " \t\n;&|()<>"
        output.append(char)
        index += 1
    return "".join(output)


def commands(source):
    joined = join_shell_lines(source)
    continued = joined != source
    source = joined
    words = []
    heredocs = []
    redirect = None
    offset = 0
    while offset < len(source):
        token = TOKEN.match(source, offset)
        if not token:
            raise ValueError("unsupported shell syntax")
        offset = token.end()
        kind, raw = token.lastgroup, token.group()
        if kind in {"newline", "separator"}:
            if redirect:
                raise ValueError("missing redirection operand")
            if words:
                yield words
                words = []
            if kind == "newline":
                for delimiter in heredocs:
                    offset = skip_heredoc(source, offset, *delimiter)
                heredocs.clear()
        elif kind == "redirect":
            if redirect:
                raise ValueError("missing redirection operand")
            redirect = raw.lstrip("0123456789")
            if continued and redirect in {"<<", "<<-"}:
                raise ValueError("continuation with a here-document")
        elif kind == "word":
            if redirect in {"<<", "<<-"}:
                match = HEREDOC_DELIMITER.fullmatch(raw)
                if not match:
                    raise ValueError("unsupported here-document delimiter")
                # Only simple literal words and matching quotes reach here.
                delimiter = shlex.split(raw)[0]
                heredocs.append((delimiter, redirect == "<<-", match["plain"] is None))
            elif redirect is None:
                words.append(checked_word(raw))
            else:
                checked_word(raw)
            redirect = None
    if redirect or heredocs:
        raise ValueError("incomplete redirection")
    if words:
        yield words


def option_value(args, index, valued_options):
    """Return the option name, optional value, and next index."""
    arg = args[index]
    name, equals, value = arg.partition("=")
    if name in valued_options and equals:
        return name, value, index + 1
    if arg in valued_options:
        next_index = index + 1
        value = args[next_index] if next_index < len(args) else None
        return arg, value, index + 2
    if len(arg) > 2 and arg[:2] in valued_options and arg[1] != "-":
        return arg[:2], arg[2:], index + 1
    return arg, None, index + 1


def leading_options(args, index, valued_options):
    options = []
    while index < len(args) and args[index].startswith("-"):
        if args[index] == "--":
            return index + 1, options
        name, value, index = option_value(args, index, valued_options)
        options.append((name, value))
    return index, options


def api_options(args):
    index = 0
    while index < len(args):
        arg = args[index]
        if arg == "--":
            yield from ((None, endpoint) for endpoint in args[index + 1 :])
            return
        if not arg.startswith("-"):
            yield None, arg
            index += 1
            continue
        if len(arg) > 2 and arg.startswith("-i"):
            # pflag permits Boolean -i before a short flag that takes a value.
            tail = arg[1:].lstrip("i")
            if tail and not tail.startswith("="):
                args[index] = "-" + tail
        name, value, index = option_value(args, index, API_VALUE_OPTIONS)
        yield name, value


def api_writes(options):
    method = None
    body = False
    for name, value in options:
        if name in API_METHOD_OPTIONS:
            method = value
        elif name in API_BODY_OPTIONS:
            body = True
    return body if method is None else method.upper() not in {"GET", "HEAD", "OPTIONS"}


def api_repository(args):
    options = list(api_options(args))
    endpoints = [value for name, value in options if name is None]
    if len(endpoints) != 1:
        raise ValueError("unresolved repository API endpoint")
    endpoint = endpoints[0]
    if any(part in {".", ".."} for part in endpoint.split("/")):
        raise ValueError("API endpoint contains path traversal")
    repository = API_REPOSITORY.fullmatch(endpoint)
    if repository is None:
        raise ValueError("API write requires a literal repository endpoint")
    hosts = [value for name, value in options if name == "--hostname"]
    if (hosts[-1] if hosts else os.getenv("GH_HOST")) != "github.com":
        raise ValueError("API write requires --hostname github.com")
    for name, value in options:
        if name in {"-H", "--header"} and (value or "").split(":", 1)[
            0
        ].strip().lower() in {"authorization", "host"}:
            raise ValueError("API write overrides the checked host or credentials")
    return repository[1].lower()


def command_prefix(words):
    index = 0
    changes = []
    assignments = set()
    while index < len(words):
        word = words[index]
        if word in SHELL_PREFIXES:
            index += 1
        elif ASSIGNMENT.match(word):
            assignments.add(word.partition("=")[0])
            index += 1
        elif word in SIMPLE_WRAPPERS:
            index, options = leading_options(
                words,
                index + 1,
                {"sudo": {"-u", "--user", "-g", "--group"}, "exec": {"-a"}}.get(
                    word, set()
                ),
            )
            if (
                word == "sudo"
                or word == "exec"
                and any(name == "-c" for name, _ in options)
            ):
                assignments.update(AUTH_ENV)
            if word == "command" and any(name in {"-v", "-V"} for name, _ in options):
                return len(words), changes, assignments
        elif word == "env":
            index, options = leading_options(
                words, index + 1, {"-u", "--unset", "-C", "--chdir"}
            )
            if any(
                name
                not in {
                    "-u",
                    "--unset",
                    "-C",
                    "--chdir",
                    "-v",
                    "--debug",
                    "-i",
                    "--ignore-environment",
                }
                for name, _ in options
            ):
                raise ValueError("unsupported env option or cluster")
            directories = [
                value for name, value in options if name in {"-C", "--chdir"}
            ]
            if directories:
                # env applies its final directory flag once. Nested env
                # invocations and separate Git -C flags still compose.
                changes.append(directories[-1])
            for name, value in options:
                if name in {"-u", "--unset"}:
                    assignments.add(value)
                elif name in {"-i", "--ignore-environment"}:
                    assignments.update(AUTH_ENV)
        else:
            break
    return index, changes, assignments


def gh_writes(args):
    noun, _ = leading_options(args, 0, GH_REPO_OPTIONS)
    if noun >= len(args) or args[noun] in {"help", "status", "version"}:
        return False
    if args[noun + 1 : noun + 2] in (["--help"], ["-h"]):
        return False
    if args[noun] == "api":
        return api_writes(api_options(args[noun + 1 :]))
    verb, _ = leading_options(args, noun + 1, GH_REPO_OPTIONS)
    if args[verb + 1 : verb + 2] in (["--help"], ["-h"]):
        return False
    return (
        verb >= len(args) or args[verb] not in READ_ONLY_GH.get(args[noun], "").split()
    )


def gh_write_repository(args):
    noun, _ = leading_options(args, 0, GH_REPO_OPTIONS)
    if args[noun] == "api":
        return api_repository(args[noun + 1 :])
    verb, _ = leading_options(args, noun + 1, GH_REPO_OPTIONS)
    group = args[noun]
    if verb >= len(args) or args[verb] not in REPO_WRITES.get(group, "").split():
        raise ValueError("unsupported or non-repository GitHub CLI write")

    selected = set()
    # Repo overrides may precede the group or the verb. All other options
    # are interpreted in the context of the selected command.
    before_group = leading_options(args, 0, GH_REPO_OPTIONS)[1]
    before_verb = leading_options(args, noun + 1, GH_REPO_OPTIONS)[1]
    options = before_group + before_verb
    if any(name not in GH_REPO_OPTIONS for name, _ in options):
        raise ValueError("unsupported option or cluster before GitHub CLI command")
    local_values, local_switches = GH_CONTEXT_OPTIONS.get((group, args[verb]), ("", ""))
    values = GH_WRITE_VALUES | set(local_values.split())
    switches = GH_WRITE_SWITCHES | set(local_switches.split())
    operands = []
    index = verb + 1
    while index < len(args):
        arg = args[index]
        if arg == "--":
            operands.extend(args[index + 1 :])
            break
        if not arg.startswith("-"):
            operands.append(arg)
            index += 1
            continue
        name, value, index = option_value(args, index, values)
        if name in values and value is not None:
            options.append((name, value))
        elif name.partition("=")[0] not in switches:
            raise ValueError("unsupported GitHub CLI switch or option cluster")
    for name, value in options:
        if name in GH_REPO_OPTIONS:
            repo = GH_REPOSITORY.fullmatch(value or "")
            if not repo:
                raise ValueError("unresolved GitHub repository override")
            selected.add(repo[1].lower())
    if group in {"issue", "pr"}:
        for arg in operands:
            if not arg.startswith(("https://", "http://")):
                continue
            selector = SELECTOR_URL.fullmatch(arg)
            if (
                not selector
                or selector[2].lower() != {"issue": "issues", "pr": "pull"}[group]
            ):
                raise ValueError("unsupported issue or pull request URL")
            selected.add(selector[1].lower())
    if len(selected) > 1:
        raise ValueError("conflicting GitHub repository selectors")
    return next(iter(selected), "")


def command_target(words, prefix, changed_directory, inherited_assignments):
    index, changes, assignments = prefix
    if index >= len(words):
        return None
    if UNRESOLVED_VALUE in words[index]:
        raise ValueError("unresolved shell executable")
    executable = words[index].rsplit("/", 1)[-1]
    args = words[index + 1 :]
    if executable in {"git", "gh"} and any(UNRESOLVED_VALUE in arg for arg in args):
        raise ValueError("unresolved Git or GitHub CLI argument")
    if args[:1] in (["--help"], ["--version"]):
        return None
    assignments = assignments | inherited_assignments
    repository = ""
    if executable == "git":
        verb, options = leading_options(args, 0, GIT_VALUE_OPTIONS)
        if args[verb : verb + 1] != ["push"] or args[verb + 1 : verb + 2] == ["-h"]:
            return None
        if assignments & GIT_LOCATION_ENV or any(
            name in GIT_LOCATION_OPTIONS for name, _ in options
        ):
            raise ValueError("unresolved Git location override")
        changes.extend(value for name, value in options if name == "-C")
    elif executable == "gh" and gh_writes(args):
        if assignments & GH_LOCATION_ENV:
            raise ValueError("unresolved GitHub location override")
        repository = gh_write_repository(args)
    else:
        return None
    if assignments & AUTH_ENV:
        raise ValueError("command-local credential override")
    if changed_directory:
        raise ValueError("unresolved preceding directory change")
    return executable, changes, repository


def changes_git_repository(words, index):
    if words[index].rsplit("/", 1)[-1] != "git":
        return False
    verb, _ = leading_options(words, index + 1, GIT_VALUE_OPTIONS)
    if words[verb : verb + 1] == ["remote"]:
        action, _ = leading_options(words, verb + 1, set())
        return action < len(words) and words[action] in GIT_REMOTE_MUTATORS
    if words[verb : verb + 1] == ["config"]:
        action, options = leading_options(
            words, verb + 1, {"--file", "-f", "--blob", "--type"}
        )
        read_flags = {
            "--get",
            "--get-all",
            "--list",
            "-l",
            "--get-regexp",
            "--get-urlmatch",
        }
        return words[action : action + 1] not in (["get"], ["list"]) and not any(
            name in read_flags for name, _ in options
        )
    return False


def target_directory(source, shell_cwd):
    targets = set()
    explicit_repos = set()
    has_gh_write = False
    needs_default = False
    changed_directory = False
    changed_repository = False
    inherited_assignments = set()
    session_locations = {
        name
        for name in GIT_LOCATION_ENV | GH_LOCATION_ENV
        if name in os.environ
        and not (
            name == "GH_HOST"
            and os.environ[name] in {"", "github.com"}
            or name == "GH_REPO"
            and not os.environ[name]
        )
    }
    for words in commands(source):
        prefix = command_prefix(words)
        index, _, assignments = prefix
        if index == len(words):
            inherited_assignments.update(assignments)
        elif words[index] in SHELL_DIRECTORY_COMMANDS:
            changed_directory = True
        elif words[index] in {"export", "unset"}:
            inherited_assignments.update(
                word.partition("=")[0] for word in words[index + 1 :]
            )
        if index < len(words) and changes_git_repository(words, index):
            changed_repository = True
        result = command_target(words, prefix, changed_directory, inherited_assignments)
        if result is None:
            continue
        executable, changes, repository = result
        if executable == "gh" and changed_repository:
            raise ValueError(
                "Git repository configuration changes precede GitHub write"
            )
        if repository:
            explicit_repos.add(repository)
        relevant_locations = (
            GIT_LOCATION_ENV if executable == "git" else GH_LOCATION_ENV
        )
        if locations := session_locations & relevant_locations:
            raise InheritedLocationError(", ".join(sorted(locations)))
        has_gh_write |= executable == "gh"
        needs_default |= executable == "gh" and not repository
        target = shell_cwd
        for directory in changes:
            if directory is None or any(char in directory for char in "$`~*?["):
                raise ValueError("nonliteral working directory")
            target = os.path.join(target, directory)
            if not os.path.isdir(target):
                raise ValueError("working directory unavailable")
        if not os.path.isdir(target):
            raise ValueError("working directory unavailable")
        targets.add(os.path.realpath(target))
    if len(targets) > 1:
        raise ValueError("multiple working directories")
    if len(explicit_repos) > 1:
        raise ValueError("multiple explicit GitHub repositories")
    if not targets:
        return None
    return (
        "gh" if has_gh_write else "git",
        next(iter(explicit_repos), ""),
        needs_default,
        next(iter(targets)),
    )


class InheritedLocationError(ValueError):
    """The user's session environment redirects repository resolution."""


if __name__ == "__main__":
    try:
        target = target_directory(sys.stdin.read(), sys.argv[1])
    except InheritedLocationError as error:
        print(error)
        sys.exit(3)
    except ValueError:
        sys.exit(2)
    if target is None:
        sys.exit(10)
    # The Bash caller consumes one complete string, including a trailing
    # newline in the path if one exists. The delimiter cannot occur in paths.
    kind, repository, needs_default, directory = target
    sys.stdout.write(f"{kind}\n{repository}\n{int(needs_default)}\n{directory}/.")
