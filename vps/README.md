# Portview maintenance on a Linux VPS

This setup targets a Debian or Ubuntu server with systemd. The server maintains the source repository. HDMI capture runs on the desktop connected to the card.

| Server time | Action |
| --- | --- |
| Every hour at minute 17 | Fetch GitHub and fast-forward a clean local `main` checkout. |
| Sunday at 03:43 | Refresh compatible Rust dependencies, run the Linux tests and release build, and push a changed lockfile to `updates/rust-YYYY-Www`. |

Review and merge the update branch on GitHub. Cron never merges a change into GitHub's main branch or publishes releases. If the branch already contains the same update for the same base commit, the job skips the push. Concurrent jobs share a lock. Check the log after a missed run. A failed build blocks publication.

## Install

Copy this directory into a trusted location on the server. Run the following commands from that directory. The first step installs Debian packages, creates a dedicated unprivileged user named `portview`, installs Rust and the [Codex CLI](https://developers.openai.com/codex/cli/) in its home, and prints its **public** SSH key.

```sh
sudo bash install.sh prepare
```

Add the public key in **Portview → Settings → Deploy keys → Add deploy key**. Give the key a unique name and enable **Allow write access**. The private key stays on the server. A write-enabled deploy key is scoped to the entire Portview repository. The branch convention is enforced by the script. Only use this setup on a trusted host and with trusted build inputs. Cargo builds run as the Portview user.

```sh
sudo bash install.sh enable
sudo crontab -u portview -l
sudo -iu portview codex --version
```

The installer checks access, clones into `/var/lib/portview/Portview`, tests push access with a dry run and runs a sync before enabling cron. Re-run the enable step to install a reviewed version of the script under `/usr/local/lib/portview`. The two marked jobs are replaced on each installation.

## Use Codex and Git interactively

```sh
sudo -iu portview
cd ~/Portview
codex login --device-auth
codex login status
git switch -c improvements/my-change
codex
```

Complete the [device sign-in](https://developers.openai.com/codex/auth/) in your browser. Review changes and run tests before committing and pushing a branch with `git push -u origin HEAD`. Return to a clean `main` checkout to resume hourly fast-forwards. Scheduled jobs use Git and Cargo directly and do not call the model.

## Check or disable

Run these commands from an administrator account. The update command performs a real push if there is a tested change.

```sh
sudo -iu portview /usr/local/lib/portview/maintain update
sudo tail -n 40 /var/lib/portview/.local/state/portview/update.log
sudo tail -n 40 /var/lib/portview/.local/state/portview/sync.log
```

To stop scheduling, run `sudo crontab -u portview -e` and remove the two lines ending in `# Portview managed job`. Revoke the server's deploy key in GitHub to withdraw repository access. Use `sudo -iu portview codex logout` to sign the CLI out.
