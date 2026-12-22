# Claude usage bar

A thin bar along the bottom of your Mac terminal window showing your Claude
plan usage: session and weekly limits with progress bars, reset times, and when
the numbers were last updated. It updates every 5 minutes. Click it to update now,
or right-click it for options.

![The five bar styles, with sample numbers](docs/styles.png)

Unofficial: not affiliated with or endorsed by Anthropic or the makers of the
terminals below.

## Install

    git clone https://github.com/batzsh/claude-usage-bar.git
    cd claude-usage-bar
    ./install.sh             # choose the look, build, start now and at every login
    ./install.sh uninstall   # remove it
    ./test.sh                # run the tests

Needs macOS, the Xcode command line tools (`xcode-select --install`) and Claude
Code, logged in to a Claude plan.

## Options

`./install.sh` asks for these. Run it again to change them, or skip the questions
with `./install.sh --bar blocks --model on`.

- **Bar style**: `dotted`, `solid`, `blocks`, `line` or `none` (percentages only).
- **Model**: shows the model used in the focused pane, such as "Opus 5.6", and
  nothing when that pane isn't running Claude Code. Off by default.
  - In Rex it follows the focused pane, but shows nothing while the app has
    several Rex sessions attached, because Rex doesn't say which one is in view.
  - Other terminals don't say which pane has focus, so the model shows only when
    that app has a single Claude Code session.
  - It appears after the first reply in a session. It is the model of the last
    reply, so after `/model` it changes with the next
    reply.

Right-click the bar to change its style, copy the numbers, open your usage page, or
choose what it shows. These work without running `./install.sh` again:

| Show | Setting | Default | |
| --- | --- | --- | --- |
| Model | `model` | off | As above |
| Effort | `effort` | off | Effort level of the last reply, such as "medium" |
| Context Size | `context` | off | Tokens in the context at the last reply, such as "41k context" |
| Open Sessions | `sessions` | off | Claude Code sessions open in any terminal, and how many are busy or waiting for you |
| Pace Marker | `pace` | on | A mark on each bar for how much of its 5 hours or 7 days has passed |
| Time Until Reset | `countdown` | on | Such as "(2h 10m)" after the reset time |

Effort and context size follow the focused pane, with the same limits as the model.
Point at the bar to see what is contributing to your usage, as `/usage` reports it.

When the window is narrow, the bars and reset times stay and the rest goes first:
the pace marker, countdown and hover details, then sessions, context and effort, the
model, and the update time. Next the bars get shorter, and a limit for one model is
hidden while it is at 0%.

Your choices are saved in `~/.config/claude-usage-bar/settings`.

## Terminals

| Terminal | Status |
| --- | --- |
| Rex | Tested |
| Terminal | Tested |
| Ghostty | Tested (1.4.0) |
| iTerm2 | Tested (3.7.10) |

To choose the apps yourself, add their bundle IDs to the settings file and run
`./install.sh` again. The list replaces the built-in one:

    apps = com.superlogical.rex, com.apple.Terminal

To find an app's bundle ID:

    osascript -e 'id of app "Ghostty"'

Editors such as VS Code have their own status bar there, which this bar would cover.

## How it works

- This is a small separate Mac program that draws over the bottom edge of the
  front terminal window. It needs no special permissions.
- It hides when no terminal is visible, or when another window covers that edge.
- It covers the bottom 22 points of the window. If it hides text, raise the
  terminal's bottom padding, if it has that setting. In Rex it is under
  Settings > Interface > Panes, and in Ghostty it is `window-padding-y`.
- Numbers come from `claude -p /usage`, which Claude Code answers without a
  model call. If an update fails, the last numbers stay, with a warning, and it
  retries every minute. It doesn't update while hidden, and catches up when shown.
- Colors follow your theme in Rex, and macOS dark or light mode elsewhere.

## Limits

- Only the front terminal window has the bar.
- It can also appear on a terminal app's own Settings window. Telling those apart
  would need an extra macOS permission.
- It can trail slightly while you drag the window.
- The model, effort, context size and sessions come from Claude Code's session files in `~/.claude`, whose format
  isn't documented and can change. They are only read, and nothing is sent anywhere.
- It reads the text of `/usage`, Rex's preferences and Rex's bundled themes. An
  update to either app could need a fix here.

## License

[MIT](LICENSE)
