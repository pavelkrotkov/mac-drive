# Always keep everything offline

Run ./tools/test-offline from the repository root on macOS with Swift and the
macOS SDK. It uses in-memory preferences, synthetic identifiers, the production
policy and paging code, and Finder predicates read from the extension plist.
It does not register a domain or access a Proton account.

## Signed application checks

Use an entitled build with a disposable account and a separate test domain.
The public ad-hoc build cannot exercise this integration.

1. Prepare remote files with recorded hashes, including a never-opened subtree,
   a folder with over 150 children, more than 5,000 items in total, and a
   Proton document. Pin one file and one folder individually.
2. Turn on **Settings → System → Always keep everything offline**. Verify both
   Finder actions disappear. Leave the Drive window closed. Check the menu
   bar for progress and sync errors. The settings message tracks metadata
   enumeration only. A badge alone does not establish local availability.
3. Create a top-level file and a populated folder remotely. Move another
   folder to the root and edit a file remotely. After sync, disconnect from
   the network before reading the files. Compare all downloadable files
   against their latest hashes. Exclude cloud-native Docs and Sheets.
4. Repeat with a network outage, low disk space, a restart midway through
   enumeration, and a full resync. Check that errors are surfaced, that
   sync recovers, and that switching accounts does not enable the option
   on the second account.
5. After downloads finish, run a Time Machine backup. Restore to a separate
   directory with networking disabled and compare hashes, including new files.
6. Turn the option off. Verify the original individual and inherited pins
   remain, the other files are eligible for eviction, and the switch itself
   does not evict anything. Repeat with a pending Online Only action and a
   rapid off/on sequence.
