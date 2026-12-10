# factum for the Omarchy bar

**What you are owed, in the bar.** In red when something is overdue. Click it for who owes you what and since when, what is left to do, and how your quarter is going.

![The factum widget in the Omarchy bar, with its card open](preview.png)

It reads everything from [factum](https://talentohq.github.io/factum/), the local invoicing app for Omarchy that your AI agent can run. It keeps no data of its own: when you record a payment in factum, or your agent does, the bar changes by itself.

## What it shows

- **In the bar:** what you are owed, like `€1,240`. Red when an invoice is overdue. Only the icon when nobody owes you anything.
- **You are owed:** each client, the amount and how late they are. Click one to open factum on its most overdue invoice.
- **To do:** drafts not issued yet, recurring invoices due today, and hours you have not invoiced.
- **This quarter:** invoiced, collected and an estimate of the VAT to pay.

**Right click** hides the amounts, for screen sharing or a coffee shop, and shows them again. It remembers. **Middle click** reads factum again.

It follows your Omarchy theme and language (English, Spanish, German, French, Italian, Dutch, Polish and Portuguese; other languages show English).

## Install

You need factum first. Its Arch package, from the [v1.0.0 release](https://github.com/talentohq/factum/releases/tag/v1.0.0), checked against its published checksum:

```sh
curl -fLO https://github.com/talentohq/factum/releases/download/v1.0.0/factum-1.0.0-1-x86_64.pkg.tar.zst
curl -fLO https://github.com/talentohq/factum/releases/download/v1.0.0/factum-1.0.0-1-x86_64.pkg.tar.zst.sha256
sha256sum -c factum-1.0.0-1-x86_64.pkg.tar.zst.sha256 && sudo pacman -U factum-1.0.0-1-x86_64.pkg.tar.zst
```

Then the plugin:

```sh
omarchy plugin add https://github.com/talentohq/factum-plugin --enable
```

To try it with factum's sample data before using your own, add `"demo": true` to the widget's entry in `~/.config/omarchy/shell.json`: `{"id": "talentohq.factum", "demo": true}`.

## Remove

```sh
omarchy plugin remove talentohq.factum
rm -f ~/.local/state/factum/omarchy-bar.json   # the remembered "hide amounts", if you used it
```

Your invoices are in factum and stay there.

## Change it

Ask your AI: "show only overdue clients in the factum widget", "list 10 clients", "hide the quarter". The plugin is a few documented QML files in `~/.config/omarchy/plugins/talentohq.factum/`, and the shell reloads it as soon as a file is saved.

Four settings can also go in the widget's entry in `~/.config/omarchy/shell.json`, without touching the code:

| Setting | Default | What it does |
|---|---|---|
| `demo` | `false` | Use factum's sample data instead of yours |
| `refreshMinutes` | `60` | How often it reads factum when nothing changes (due dates move with the calendar) |
| `maxClients` | `5` | Clients listed in the card before "and N more" |
| `showQuarter` | `true` | The "This quarter" block |

## How it works

- It runs `factum --json report aging`, `invoice list --status draft`, `recurring due`, `time list --unbilled` and `report period` for this quarter. All are read-only: the plugin never changes your invoices.
- It reads again when factum's database changes (it watches the file, it does not poll), when you open the card, and once an hour.
- Each command runs as `factum --json … | head -c` 4 MB, with fixed arguments, so no answer larger than 4 MB ever reaches the shell; a longer one shows an error instead.
- Everything factum answers is treated as untrusted text: shown as plain text, sizes capped, and never passed to a shell. Opening an invoice runs `factum open <number>` with the number checked first.
- No network access. Nothing leaves your computer.

**Dependencies:** [factum](https://github.com/talentohq/factum) 1.0 or newer, on Omarchy with its shell (Quattro). Nothing else.

## Contributing

Issues and pull requests are welcome at https://github.com/talentohq/factum-plugin. The logic is in `Model.js`, tested with `node --test tests/`; the screen is `BarWidget.qml` and `Card.qml`, and the texts are in `i18n/`.

## License

MIT. Made by [TalentoHQ](https://talentohq.com).
