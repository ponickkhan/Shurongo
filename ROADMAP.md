# Shurongo roadmap

Priorities can change with feedback. This is a direction for the project, without promised dates.

## Now — reliable transfers and recovery

- Test interrupted folder transfers on more SFTP servers and S3 configurations. Confirm that completed files stay untouched and interrupted work resumes on the original endpoint.
- Make it easier to resolve a changed destination, a moved partial file or an expired login.
- Check upgrades, keyboard routing in split terminals, and menu bar alerts on more Macs.

## Next — everyday infrastructure work

- Preview batch renames with conflict checks before applying any changes.
- Explore jump hosts, AWS IAM Identity Center and role assumption.
- Improve terminal customization and let snippets use values from the current project.

## Longer term

- Investigate Developer ID signing and Apple notarization. Current builds are ad hoc signed.
- Establish reproducible terminal dependency upgrades and expand account isolation tests.
- Improve the build and contribution workflow for Swift developers.

[Suggest a workflow](https://github.com/ponickkhan/Shurongo/issues/new/choose). Tell us what you do today, what slows you down and what a successful outcome would look like.
