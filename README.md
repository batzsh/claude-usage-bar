# Claude usage bar

A thin bar along the bottom of your Mac terminal window showing your Claude
plan usage: session and weekly limits with progress bars, reset times, and when
the numbers were last updated. It updates every 5 minutes. Click it to update now.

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
- It covers the bottom 22 points of the window. If it hides text, set the terminal's
  vertical padding to 22, if it has that setting. In Rex it is under
  Settings > Interface > Panes, and in Ghostty it is `window-padding-y`. With less,
  the text can fit on one screen and be cut off on another, because the space left
  under the last row depends on the window's height.
- Numbers come from `claude -p /usage`, which Claude Code answers without a
  model call. If an update fails, the last numbers stay, with a warning, and it
  retries every minute. It doesn't update while hidden, and catches up when shown.
- Colors follow your theme in Rex, and macOS dark or light mode elsewhere.

## Limits

- Only the front terminal window has the bar.
- It can also appear on a terminal app's own Settings window, unless that window is
  inside a larger terminal window. A smaller terminal window inside a larger one of
  the same app doesn't get the bar either: the larger one keeps it. Telling windows
  apart properly would need an extra macOS permission.
- It can trail slightly while you drag the window.
- The model comes from Claude Code's session files in `~/.claude`, whose format
  isn't documented and can change. They are only read, and nothing is sent anywhere.
- It reads the text of `/usage`, Rex's preferences and Rex's bundled themes. An
  update to either app could need a fix here.

## License

[MIT](LICENSE)
