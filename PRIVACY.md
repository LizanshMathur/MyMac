# Privacy

My Mac works locally. It reads bundled help, optional IT-managed JSON configuration, and approved logo artwork when supplied in the managed runtime folder. App checks read local app names, bundle identifiers, versions, builds, and paths. Device Status displays local operating system, hardware, memory, storage, battery, FileVault, network path, and uptime information. Network path reflects local system state.

Support summaries are editable in the panel and drafts are kept in memory during the current session. They can include the question entered, the help reference, and evidence from the app check the user selected. Review the summary and remove private names, paths, and other unnecessary details before sharing it. **Copy summary** puts the text on the system clipboard. After an explicit confirmation, MyMac rechecks current trusted routing and verifies the installed Outlook identity before handing over the recipient, subject, and summary. A routing change keeps the draft in MyMac and requires another review. The user decides whether to send the message in Outlook. Outlook and any receiving service handle the draft or message under their own policies.

My Mac has no background telemetry and makes no network calls to Jamf. The optional Jamf runner is a separate IT-side script. IT can use it to query Jamf and generate an approval snapshot. Keep its credentials on the runner. Runtime configuration is readable by standard users and should contain only information appropriate for that audience.

The offline admin KB Builder processes the selected workbook in browser memory. It generates a local JSON download and sends no workbook data to a service. The workbook stays in IT storage. Deployed KB content is readable by standard users.
