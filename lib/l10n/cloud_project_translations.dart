// Sharing presentation resources used by L10n. Do not translate user-entered names.
const cloudProjectTranslations = <String, Map<String, String>>{
  "en": {
    "This device copy is unavailable. Refresh your library and try again.": "This device copy is unavailable. Refresh your library and try again.",
    "Original opened with unavailable plugins disabled. Rendered audio is available for the full sound.": "Original opened with unavailable plugins disabled. Rendered audio is available for the full sound.",
    "Plugin audio": "Plugin audio",
    "This row was stemmed to audio because this device does not have: {plugins}.": "This row was stemmed to audio because this device does not have: {plugins}.",
    // Project plugin recovery and optional prepared playback.
    "Some plugins are unavailable. Their instruments are silent and effects are skipped. Your notes and settings are kept. See Project Settings for details.": "Some plugins are unavailable. Their instruments are silent and effects are skipped. Your notes and settings are kept. See Project Settings for details.",
    "Details": "Details",
    "Open Original": "Open Original",
    "Listen to rendered audio": "Listen to rendered audio",
    "Edit the Original with unavailable plugins disabled.": "Edit the Original with unavailable plugins disabled.",
    "Play the rendered audio. Editing requires a separate copy.": "Play the rendered audio. Editing requires a separate copy.",
    "Comments could not be saved. Try again.": "Comments could not be saved. Try again.",
    "Rendered audio is out of date. Prepare it again on a device with the plugins.": "Rendered audio is out of date. Prepare it again on a device with the plugins.",
    "Could not open this audio view. Try again.": "Could not open this audio view. Try again.",
    "Prepare audio on a device with all of this project’s plugins.": "Prepare audio on a device with all of this project’s plugins.",
    "Some instruments remain unavailable. Saved settings are kept.": "Some instruments remain unavailable. Saved settings are kept.",
    "Desktop plugins restored from the saved project snapshots.": "Desktop plugins restored from the saved project snapshots.",
    "Plugin restore retried. Remaining issues: {count}.": "Plugin restore retried. Remaining issues: {count}.",
    "This instrument is unavailable on this device. Its MIDI notes and plugin settings are kept; it will stay silent until you choose an available instrument.": "This instrument is unavailable on this device. Its MIDI notes and plugin settings are kept; it will stay silent until you choose an available instrument.",
    "Waiting to restore this instrument from the saved project.": "Waiting to restore this instrument from the saved project.",
    "Instrument unavailable": "Instrument unavailable",
    "{name} is silent on this device. MIDI notes and plugin settings are kept.": "{name} is silent on this device. MIDI notes and plugin settings are kept.",
    "This plugin is unavailable on this device. Its settings are kept; audio passes through without it.": "This plugin is unavailable on this device. Its settings are kept; audio passes through without it.",
    "Project Recovery": "Project Recovery",
    "No recovery or missing-asset notices for this session.": "No recovery or missing-asset notices for this session.",
    "Retry Desktop Plugin Restore": "Retry Desktop Plugin Restore",
    "Instrument: {name}": "Instrument: {name}",
    "Row {row} FX: {name}": "Row {row} FX: {name}",
    "Master FX: {name}": "Master FX: {name}",
    "Row {row} FX Missing Plugin": "Row {row} FX Missing Plugin",
    "Row {row} FX Restored Approximately": "Row {row} FX Restored Approximately",
    "Master FX Missing Plugin": "Master FX Missing Plugin",
    "Master FX Restored Approximately": "Master FX Restored Approximately",
    "Instrument Plugin Missing": "Instrument Plugin Missing",
    "Waiting to restore this plugin from the saved project.": "Waiting to restore this plugin from the saved project.",
    "Restoring plugin from saved project state.": "Restoring plugin from saved project state.",
    "Retrying restore from saved project state.": "Retrying restore from saved project state.",
    "Retrying instrument restore from saved project state.": "Retrying instrument restore from saved project state.",
    "Restoring instrument from saved project state.": "Restoring instrument from saved project state.",
    "Restored successfully.": "Restored successfully.",
    "The instrument plugin could not be instantiated on this Mac.": "The instrument plugin could not be instantiated on this Mac.",
    "The plugin could not be instantiated on this Mac.": "The plugin could not be instantiated on this Mac.",
    "Plugin is quarantined after a previous crash during load. Use Retry to attempt loading it again.": "Plugin is quarantined after a previous crash during load. Use Retry to attempt loading it again.",
    "The plugin loaded, but Mixroom could only restore exposed parameters instead of the full saved plugin chunk.": "The plugin loaded, but Mixroom could only restore exposed parameters instead of the full saved plugin chunk.",
    "The MIDI clip and saved plugin state were kept, but the live instrument could not be restored.": "The MIDI clip and saved plugin state were kept, but the live instrument could not be restored.",
    "Project opened: {notice}. See Project Settings for details.": "Project opened: {notice}. See Project Settings for details.",
    "Project opened with {count} loading notices. See Project Settings for details.": "Project opened with {count} loading notices. See Project Settings for details.",
    "This project belongs to another account, so it cannot be saved to this account’s cloud.": "This project belongs to another account, so it cannot be saved to this account’s cloud.",
    "Saved on this device. This project belongs to another account, so it cannot be saved to this account’s cloud.": "Saved on this device. This project belongs to another account, so it cannot be saved to this account’s cloud.",
    "Project belongs to another account": "Project belongs to another account",
    "You cannot save or share this project to the current account’s cloud. Sign in to the original account, or save a copy on this device to share from this account. The copy will not include the other account’s comments.": "You cannot save or share this project to the current account’s cloud. Sign in to the original account, or save a copy on this device to share from this account. The copy will not include the other account’s comments.",
    "Another account started this cloud save, so you cannot finish or share it with this account. Sign in to that account, or save a copy on this device to share from this account. The copy will not include the other account’s comments.": "Another account started this cloud save, so you cannot finish or share it with this account. Sign in to that account, or save a copy on this device to share from this account. The copy will not include the other account’s comments.",
    "Comments are unavailable because another account started this cloud save.": "Comments are unavailable because another account started this cloud save.",
    "Comments are unavailable because this project belongs to another account.": "Comments are unavailable because this project belongs to another account.",
    "Learn more": "Learn more",
    "Cloud save started by another account": "Cloud save started by another account",
    "A cloud save for this project was started under another account. Sign in to that account to finish it, or save a separate copy on this device. Comments from the other account will not be included.": "A cloud save for this project was started under another account. Sign in to that account to finish it, or save a separate copy on this device. Comments from the other account will not be included.",
    "This cloud save was started under another account, so it cannot be completed or shared with this account. Sign in to the original account or save a separate copy on this device. Comments from the other account will not be included.": "This cloud save was started under another account, so it cannot be completed or shared with this account. Sign in to the original account or save a separate copy on this device. Comments from the other account will not be included.",
    "A cloud save for this project was started under another account and cannot be completed with this account.": "A cloud save for this project was started under another account and cannot be completed with this account.",
    "Saved on this device. A cloud save for this project was started under another account and cannot be completed with this account.": "Saved on this device. A cloud save for this project was started under another account and cannot be completed with this account.",
    "Project linked to another account": "Project linked to another account",
    "This project is linked to another account. Sign in to that account to save or share it in the cloud, or save a separate copy on this device. Comments from the other account will not be included.": "This project is linked to another account. Sign in to that account to save or share it in the cloud, or save a separate copy on this device. Comments from the other account will not be included.",
    "Comments unavailable · Learn more": "Comments unavailable · Learn more",
    "This project is linked to another account, so it cannot be saved to this account’s cloud.": "This project is linked to another account, so it cannot be saved to this account’s cloud.",
    "Saved on this device. This project is linked to another account, so it cannot be saved to this account’s cloud.": "Saved on this device. This project is linked to another account, so it cannot be saved to this account’s cloud.",
    "The copy could not be saved. Your original project is unchanged.": "The copy could not be saved. Your original project is unchanged.",
    "This project cannot be copied from its listen-only version.": "This project cannot be copied from its listen-only version.",
    "Saved a separate copy: {name}": "Saved a separate copy: {name}",
    "Loading locations…": "Loading locations…",
    "Could not load locations. Retry": "Could not load locations. Retry",
    "Choose a version": "Choose a version",
    "Saved to cloud": "Saved to cloud",
    "This project changed on this device and in the cloud. Your device copy is saved. Open the cloud version, or save your changes as a separate project.": "This project changed on this device and in the cloud. Your device copy is saved. Open the cloud version, or save your changes as a separate project.",
    "Free Local Projects: {count} of {limit} used": "Free Local Projects: {count} of {limit} used",
    "Access to this space has expired. Contact your school or studio administrator to restore it.": "Access to this space has expired. Contact your school or studio administrator to restore it.",
    "Editing is paused for this space. Ask your school or studio administrator to check its subscription or access.": "Editing is paused for this space. Ask your school or studio administrator to check its subscription or access.",
    "You have view-only access to this space. Contact your school or studio administrator if you need to edit.": "You have view-only access to this space. Contact your school or studio administrator if you need to edit.",
    "All locations": "All locations",
    "Location": "Location",
    "Create project in": "Create project in",
    "This location is no longer available.": "This location is no longer available.",

    "My Projects": "My Projects",
    "Add projects": "Add projects",
    "Sync failed · Retry": "Sync failed · Retry",
    "Saved on this device · Cloud save pending": "Saved on this device · Cloud save pending",
    "Saved on this device · Cloud project limit reached": "Saved on this device · Cloud project limit reached",
    "Saved on this device · Cloud storage full": "Saved on this device · Cloud storage full",
    "Saved on this device · Cloud save paused": "Saved on this device · Cloud save paused",
    "Download to open": "Download to open",
    "Delete Project": "Delete Project",
    "Last saved to cloud": "Last saved to cloud",
    "Storage": "Storage",
    "Free up device space. Your projects stay in the cloud.": "Free up device space. Your projects stay in the cloud.",
    "Sync before removing from this device.": "Sync before removing from this device.",
    "No projects on this device.": "No projects on this device.",
    "Could not load cloud projects. Retry": "Could not load cloud projects. Retry",
    "Connect to the cloud before deleting this project.": "Connect to the cloud before deleting this project.",
    "Local files and history for “{name}” will be removed. The cloud copy stays in your library. Download it again to open it.": "Local files and history for “{name}” will be removed. The cloud copy stays in your library. Download it again to open it.",
    "Delete {count} projects from your library and cloud across devices?": "Delete {count} projects from your library and cloud across devices?",
    "Only the Owner can rename a cloud project.": "Only the Owner can rename a cloud project.",
    "Project renamed in cloud. The device title could not be updated.": "Project renamed in cloud. The device title could not be updated.",
    "Preparing to share…": "Preparing to share…",
    "Preparing audio for sharing…": "Preparing audio for sharing…",
    "On devices missing plugins, the affected instruments are silent and effects are skipped. Prepare audio to share the full sound.": "On devices missing plugins, the affected instruments are silent and effects are skipped. Prepare audio to share the full sound.",
    "Sharing preparation could not be recorded on this device. Check available storage, then retry. Your local work and any completed publications are kept.": "Sharing preparation could not be recorded on this device. Check available storage, then retry. Your local work and any completed publications are kept.",
    "The project could not be packaged. Check the project files and available device storage, then try again. Your local work is kept.": "The project could not be packaged. Check the project files and available device storage, then try again. Your local work is kept.",
    "This project contains unsupported or damaged data. Open and save it, then try sharing again. Your local work is kept.": "This project contains unsupported or damaged data. Open and save it, then try sharing again. Your local work is kept.",
    " · Opening…": " · Opening…",
    " · Owner": " · Owner",
    " · Saving to cloud…": " · Saving to cloud…",
    "A Viewer source cannot be published.":
        "A Viewer source cannot be published.",
    "A cloud save is finishing. Retry Remove from Device after it completes.": "A cloud save is finishing. Retry Remove from Device after it completes.",
    "A cloud save is finishing. Your device draft is kept. Try again when it completes.": "A cloud save is finishing. Your device draft is kept. Try again when it completes.",
    "A cloud save is in progress. Wait before preparing another.":
        "A cloud save is in progress. Wait before preparing another.",
    "A cloud save is still finishing. Retry opening this project after it completes.": "A cloud save is still finishing. Retry opening this project after it completes.",
    "A family member advanced its working base during preparation. Its work is kept.": "A family member advanced its working base during preparation. Its work is kept.",
    "A newer cloud revision is available":
        "A newer cloud revision is available",
    "A newer cloud revision is available · Device draft kept":
        "A newer cloud revision is available · Device draft kept",
    "A newer cloud revision is available. Your device draft and its working base are kept.": "A newer cloud revision is available. Your device draft and its working base are kept.",
    "A newer cloud version exists": "A newer cloud version exists",
    "A retained family member has an invalid binding. Files are kept.":
        "A retained family member has an invalid binding. Files are kept.",
    "A saved Frozen mix has a different cloud association. Its content is kept.": "A saved Frozen mix has a different cloud association. Its content is kept.",
    "A saved family member changed identity. Its content is kept.":
        "A saved family member changed identity. Its content is kept.",
    "AI prompt": "AI prompt",
    "Access change confirmed. Refreshing current access.":
        "Access change confirmed. Refreshing current access.",
    "Access changed · Retry draft recovery":
        "Access changed · Retry draft recovery",
    "Access changed · Save a copy to keep editing":
        "Access changed · Save a copy to keep editing",
    "Access changed. Device cache protection needs recovery; its files are kept.": "Access changed. Device cache protection needs recovery; its files are kept.",
    "Access check unavailable · Device work kept · Retry Refresh access":
        "Access check unavailable · Device work kept · Retry Refresh access",
    "Access check unavailable · Refresh access to retry":
        "Access check unavailable · Refresh access to retry",
    "Access checking timed out.": "Access checking timed out.",
    "Access checking was cancelled.": "Access checking was cancelled.",
    "Access could not be verified · Refresh access to retry":
        "Access could not be verified · Refresh access to retry",
    "Access could not be verified. Sign in to the invited account or retry. Your device work is kept.": "Access could not be verified. Sign in to the invited account or retry. Your device work is kept.",
    "Access request cancelled.": "Access request cancelled.",
    "Access verified": "Access verified",
    "Access was granted. Reopen the project to verify and use it.":
        "Access was granted. Reopen the project to verify and use it.",
    "Add an audio clip before detecting project BPM.":
        "Add an audio clip before detecting project BPM.",
    "All channels": "All channels",
    "An access request is already pending.":
        "An access request is already pending.",
    "An audio asset changed while preparing this save. Retry.":
        "An audio asset changed while preparing this save. Retry.",
    "An audio asset required by this snapshot is missing. Your local work is kept.": "An audio asset required by this snapshot is missing. Your local work is kept.",
    "Anyone with the link": "Anyone with the link",
    "Anyone with the link can view after signing in. Edit requires direct access.": "Anyone with the link can view after signing in. Edit requires direct access.",
    "Approve": "Approve",
    "Ask the Owner for access to this project.":
        "Ask the Owner for access to this project.",
    "Ask the Owner for permission to edit this project.":
        "Ask the Owner for permission to edit this project.",
    "Audio Routing": "Audio Routing",
    "Authenticated cloud downloads are disabled.":
        "Authenticated cloud downloads are disabled.",
    "Authenticated cloud downloads are not configured.":
        "Authenticated cloud downloads are not configured.",
    "Authenticated cloud downloads are temporarily disabled. Your local project is still available.": "Authenticated cloud downloads are temporarily disabled. Your local project is still available.",
    "Auto Detect Project BPM": "Auto Detect Project BPM",
    "Auto cloud saves": "Auto cloud saves",
    "Auto deferred": "Auto deferred",
    "Auto paused": "Auto paused",
    "Auto retrying": "Auto retrying",
    "Auto save deferred until the editor is ready.":
        "Auto save deferred until the editor is ready.",
    "Auto save deferred.": "Auto save deferred.",
    "Bleed risk is low for the current route.":
        "Bleed risk is low for the current route.",
    "Bleed risk: speaker playback may be captured by the recording input.":
        "Bleed risk: speaker playback may be captured by the recording input.",
    "Browse": "Browse",
    "Browse source": "Browse source",
    "Cached access refresh timed out.": "Cached access refresh timed out.",
    "Can Edit": "Can Edit",
    "Cancel cloud save": "Cancel cloud save",
    "Cancel upload": "Cancel upload",
    "Cancellation unconfirmed · Retry to check the same save":
        "Cancellation unconfirmed · Retry to check the same save",
    "Change access": "Change access",
    "Change {value1} from {value2} to {value3} access?":
        "Change {value1} from {value2} to {value3} access?",
    "Channel": "Channel",
    "Checking access…": "Checking access…",
    "Checking cloud save…": "Checking cloud save…",
    "Choose Approve or Decline for this project.":
        "Choose Approve or Decline for this project.",
    "Choose View or Edit access.": "Choose View or Edit access.",
    "Choose a collaborator’s View or Edit access.":
        "Choose a collaborator’s View or Edit access.",
    "Clear search": "Clear search",
    "Cloud access could not be refreshed. Opened this device copy in View Only.": "Cloud access could not be refreshed. Opened this device copy in View Only.",
    "Cloud access could not be refreshed. This device draft uses your last verified Edit access; changes stay on this device.": "Cloud access could not be refreshed. This device draft uses your last verified Edit access; changes stay on this device.",
    "Cloud access is temporarily unavailable. Please retry.":
        "Cloud access is temporarily unavailable. Please retry.",
    "Cloud access removed · Save a copy to keep editing":
        "Cloud access removed · Save a copy to keep editing",
    "Cloud authorization failed. Please retry.":
        "Cloud authorization failed. Please retry.",
    "Cloud download URL was not returned.":
        "Cloud download URL was not returned.",
    "Cloud download failed. Please retry.":
        "Cloud download failed. Please retry.",
    "Cloud download metadata did not match. Please retry.":
        "Cloud download metadata did not match. Please retry.",
    "Cloud downloads are temporarily disabled.":
        "Cloud downloads are temporarily disabled.",
    "Cloud downloads are temporarily disabled. Opened the copy on this device.": "Cloud downloads are temporarily disabled. Opened the copy on this device.",
    "Cloud families could not be loaded. Retry.":
        "Cloud families could not be loaded. Retry.",
    "Cloud opening was cancelled. Please try again.":
        "Cloud opening was cancelled. Please try again.",
    "Cloud project": "Cloud project",
    "Cloud project changed": "Cloud project changed",
    "Cloud publication could not be confirmed. Your work is kept. Retry to check its outcome.": "Cloud publication could not be confirmed. Your work is kept. Retry to check its outcome.",
    "Cloud publication is disabled. Your work is kept.":
        "Cloud publication is disabled. Your work is kept.",
    "Cloud publication is temporarily disabled. Your local work is kept.":
        "Cloud publication is temporarily disabled. Your local work is kept.",
    "Cloud publication returned invalid data. Retry this save.":
        "Cloud publication returned invalid data. Retry this save.",
    "Cloud response timed out.": "Cloud response timed out.",
    "Cloud save cancelled · Device draft kept":
        "Cloud save cancelled · Device draft kept",
    "Cloud save could not be confirmed. Retry the same save.":
        "Cloud save could not be confirmed. Retry the same save.",
    "Cloud save could not be confirmed. Your work is kept.":
        "Cloud save could not be confirmed. Your work is kept.",
    "Cloud save deferred until playback or recording stops.":
        "Cloud save deferred until playback or recording stops.",
    "Cloud save mode unavailable · Device draft kept":
        "Cloud save mode unavailable · Device draft kept",
    "Cloud save needs confirmation · Recover save":
        "Cloud save needs confirmation · Recover save",
    "Cloud save unavailable. Your device draft is kept.":
        "Cloud save unavailable. Your device draft is kept.",
    "Cloud saving is disabled. Your device draft and upload intent are kept.": "Cloud saving is disabled. Your device draft and upload intent are kept.",
    "Cloud storage accounting needs preparation. Your local work is kept; please contact support.": "Cloud storage accounting needs preparation. Your local work is kept; please contact support.",
    "Cloud updates paused": "Cloud updates paused",
    "Cloud upload URL was not returned.": "Cloud upload URL was not returned.",
    "Collapse mixes": "Collapse mixes",
    "Copy invitation link": "Copy invitation link",
    "Could not apply audio device settings":
        "Could not apply audio device settings",
    "Could not detect project BPM.": "Could not detect project BPM.",
    "Could not load shared projects. Please retry.":
        "Could not load shared projects. Please retry.",
    "Could not open shared project": "Could not open shared project",
    "Could not open this shared project. Please retry.":
        "Could not open this shared project. Please retry.",
    "Could not retain the project destination.":
        "Could not retain the project destination.",
    "Could not show the saved export.": "Could not show the saved export.",
    "Could not verify project sharing. Please retry.":
        "Could not verify project sharing. Please retry.",
    "Create Frozen mix in shared project":
        "Create Frozen mix in shared project",
    "Current Edit access is required to create a shared Frozen mix.":
        "Current Edit access is required to create a shared Frozen mix.",
    "Current access does not need this request. Refresh access.":
        "Current access does not need this request. Refresh access.",
    "Current compatible audio is required. Open this project with its plugins and prepare it first.": "Current compatible audio is required. Open this project with its plugins and prepare it first.",
    "Current project access could not be verified. Your draft is kept.":
        "Current project access could not be verified. Your draft is kept.",
    "Decision confirmed. The list reflects current requests.":
        "Decision confirmed. The list reflects current requests.",
    "Decline": "Decline",
    "Decline the request from": "Decline the request from",
    "Decline the request from {name}?": "Decline the request from {name}?",
    "Delete this mix": "Delete this mix",
    "Delete this mix from cloud?": "Delete this mix from cloud?",
    "Delete whole song": "Delete whole song",
    "Delete whole song from cloud?": "Delete whole song from cloud?",
    "Deleted from cloud; Recent cleanup needs Retry. Device files are kept.": "Deleted from cloud; Recent cleanup needs Retry. Device files are kept.",
    "Demo": "Demo",
    "Demos": "Demos",
    "Detecting project BPM...": "Detecting project BPM...",
    "Device copy needs recovery": "Device copy needs recovery",
    "Device draft": "Device draft",
    "Device draft kept": "Device draft kept",
    "Device sync needs recovery": "Device sync needs recovery",
    "Disable link": "Disable link",
    "Disable this link? People without direct access will no longer be able to download or request access.": "Disable this link? People without direct access will no longer be able to download or request access.",
    "Draft assets changed while preserving work. Retry.":
        "Draft assets changed while preserving work. Retry.",
    "Draft backup changed. Files are kept.":
        "Draft backup changed. Files are kept.",
    "Draft destination changed. Files are kept.":
        "Draft destination changed. Files are kept.",
    "Draft recovery failed; keep this window open and retry recovery.":
        "Draft recovery failed; keep this window open and retry recovery.",
    "Draft replacement binding changed. Files are kept.":
        "Draft replacement binding changed. Files are kept.",
    "Draft replacement is incomplete. Files are kept.":
        "Draft replacement is incomplete. Files are kept.",
    "Draft replacement outcome is uncertain. Files are kept.":
        "Draft replacement outcome is uncertain. Files are kept.",
    "Draft restore is uncertain. Files are kept.":
        "Draft restore is uncertain. Files are kept.",
    "Edit": "Edit",
    "Edit access": "Edit access",
    "Edit access available · Reopen the project to verify it":
        "Edit access available · Reopen the project to verify it",
    "Edit access changed. Private draft recovery needs attention; the source stays protected.": "Edit access changed. Private draft recovery needs attention; the source stays protected.",
    "Edit access granted": "Edit access granted",
    "Edit access is no longer available. Your device draft is kept; save an independent copy.": "Edit access is no longer available. Your device draft is kept; save an independent copy.",
    "Edit access is no longer available. Your draft is kept; save an independent copy to continue editing.": "Edit access is no longer available. Your draft is kept; save an independent copy to continue editing.",
    "Edit access is unavailable": "Edit access is unavailable",
    "Edit access is unavailable in this build.":
        "Edit access is unavailable in this build.",
    "Edit access request pending": "Edit access request pending",
    "Edit access requests are unavailable in this build.":
        "Edit access requests are unavailable in this build.",
    "Edit invitations are unavailable in this build.":
        "Edit invitations are unavailable in this build.",
    "Editing and future cloud saves will stop when access is checked. Downloaded work may remain.": "Editing and future cloud saves will stop when access is checked. Downloaded work may remain.",
    "Editor Auto saving is disabled. Your device draft is kept.":
        "Editor Auto saving is disabled. Your device draft is kept.",
    "Editor cloud saving is temporarily disabled. Your device draft is kept.": "Editor cloud saving is temporarily disabled. Your device draft is kept.",
    "Enable link": "Enable link",
    "Enable the link before copying.": "Enable the link before copying.",
    "Enter a username or email address.": "Enter a username or email address.",
    "Enter a valid username or email.": "Enter a valid username or email.",
    "Export again": "Export again",
    "Export audio": "Export audio",
    "Export progress": "Export progress",
    "Export project": "Export project",
    "Export your project into WAV, MP3, FLAC, etc.":
        "Export your project into WAV, MP3, FLAC, etc.",
    "Finish Prepare for sharing or Retry before opening the cloud publication. Your local work is available on this device.": "Finish Prepare for sharing or Retry before opening the cloud publication. Your local work is available on this device.",
    "Finish access checking or retry draft recovery before saving a copy.":
        "Finish access checking or retry draft recovery before saving a copy.",
    "Finish compatible-version preparation first":
        "Finish compatible-version preparation first",
    "Finish draft recovery before leaving this window.":
        "Finish draft recovery before leaving this window.",
    "Finish draft recovery before saving a copy.":
        "Finish draft recovery before saving a copy.",
    "Finish or cancel the pending first publication before renaming or removing this project. Your local work is kept.": "Finish or cancel the pending first publication before renaming or removing this project. Your local work is kept.",
    "Finish or cancel the cloud save before renaming or removing this project. Your work is kept.": "Finish or cancel the cloud save before renaming or removing this project. Your work is kept.",
    "Finish or recover the cloud save before renaming this project. Your work is kept.": "Finish or recover the cloud save before renaming this project. Your work is kept.",
    "Finish the retained family preparation first.":
        "Finish the retained family preparation first.",
    "Frozen mix recovered on this device. Your unsaved source work remains open.": "Frozen mix recovered on this device. Your unsaved source work remains open.",
    "Grant {role} access to {name}?": "Grant {role} access to {name}?",
    "Grant {value1} access to": "Grant {value1} access to",
    "Importing recording…": "Importing recording…",
    "Input": "Input",
    "Input monitoring": "Input monitoring",
    "Invalid cloud group identity.": "Invalid cloud group identity.",
    "Invalid cloud group response.": "Invalid cloud group response.",
    "Invalid cloud save intent.": "Invalid cloud save intent.",
    "Invalid draft recovery": "Invalid draft recovery",
    "Invalid draft recovery time": "Invalid draft recovery time",
    "Invalid draft replacement. Files are kept.":
        "Invalid draft replacement. Files are kept.",
    "Invalid link outcome.": "Invalid link outcome.",
    "Invalid manifest": "Invalid manifest",
    "Invalid project destination.": "Invalid project destination.",
    "Invalid project link.": "Invalid project link.",
    "Invalid recovery": "Invalid recovery",
    "Invalid request status.": "Invalid request status.",
    "Invalid shared Frozen destination.": "Invalid shared Frozen destination.",
    "Invalid shared access provenance.": "Invalid shared access provenance.",
    "Invalid transfer": "Invalid transfer",
    "Invitation confirmed. Current access may have changed since this invitation.": "Invitation confirmed. Current access may have changed since this invitation.",
    "Invitation link copied.": "Invitation link copied.",
    "Last opened : {time}": "Last opened : {time}",
    "Link action cancelled.": "Link action cancelled.",
    "Link disabled. Direct invitations keep their permissions.":
        "Link disabled. Direct invitations keep their permissions.",
    "Link settings changed. Refresh and confirm again.":
        "Link settings changed. Refresh and confirm again.",
    "Link settings changed. Review the current settings and confirm again.":
        "Link settings changed. Review the current settings and confirm again.",
    "Link settings confirmed.": "Link settings confirmed.",
    "Linked recovery asset": "Linked recovery asset",
    "Live mic monitoring is enabled for the current route.":
        "Live mic monitoring is enabled for the current route.",
    "Live mic monitoring is off for the current route.":
        "Live mic monitoring is off for the current route.",
    "Load more": "Load more",
    "Load more mixes": "Load more mixes",
    "Load more songs": "Load more songs",
    "Loading projects…": "Loading projects…",
    "MIDI Input Channel": "MIDI Input Channel",
    "Manage access": "Manage access",
    "Manual cloud saves": "Manual cloud saves",
    "Master Gain": "Master Gain",
    "Master Pan": "Master Pan",
    "Mismatched access account": "Mismatched access account",
    "Mismatched project access": "Mismatched project access",
    "Missing bundled source": "Missing bundled source",
    "Missing verified cache acknowledgement":
        "Missing verified cache acknowledgement",
    "Mix listing did not advance. Refresh and retry.":
        "Mix listing did not advance. Refresh and retry.",
    "Mix metadata is still catching up. Refresh or retry search.":
        "Mix metadata is still catching up. Refresh or retry search.",
    "Mixes could not be loaded. Retry.": "Mixes could not be loaded. Retry.",
    "Monitoring is unavailable for the current audio route.":
        "Monitoring is unavailable for the current audio route.",
    "More than one Frozen candidate needs recovery. Files are kept.":
        "More than one Frozen candidate needs recovery. Files are kept.",
    "My Cloud": "My Cloud",
    "New invitation": "New invitation",
    "No account found. Check the username or verified email.":
        "No account found. Check the username or verified email.",
    "No collaborators yet.": "No collaborators yet.",
    "No effects": "No effects",
    "No effects on this row": "No effects on this row",
    "No matching Frozen recovery intent is available. Files are kept.":
        "No matching Frozen recovery intent is available. Files are kept.",
    "No pending requests.": "No pending requests.",
    "No preserved device drafts are available.":
        "No preserved device drafts are available.",
    "No private device draft is available.":
        "No private device draft is available.",
    "No projects shared with you yet.": "No projects shared with you yet.",
    "No selected row": "No selected row",
    "Not on device": "Not on device",
    "On cloud": "On cloud",
    "On device · Cloud update available": "On device · Cloud update available",
    "On device · No newer cloud version": "On device · No newer cloud version",
    "On device · Up to date": "On device · Up to date",
    "On this device": "On this device",
    "Only a current Viewer can request Edit access. Refresh access or reopen the project.": "Only a current Viewer can request Edit access. Refresh access or reopen the project.",
    "Only a saved personal Original can be prepared.":
        "Only a saved personal Original can be prepared.",
    "Only invited people can open. Others with an enabled link can request access.": "Only invited people can open. Others with an enabled link can request access.",
    "Only the Owner can delete a shared mix.":
        "Only the Owner can delete a shared mix.",
    "Only the Owner can delete a shared song.":
        "Only the Owner can delete a shared song.",
    "Only the Owner can manage links.": "Only the Owner can manage links.",
    "Only the Owner can prepare a local family.":
        "Only the Owner can prepare a local family.",
    "Only the owner can change access.": "Only the owner can change access.",
    "Only the owner can publish this project.":
        "Only the owner can publish this project.",
    "Only the owner can review requests.":
        "Only the owner can review requests.",
    "Only the project owner can invite people.":
        "Only the project owner can invite people.",
    "Only the project owner can manage access.":
        "Only the project owner can manage access.",
    "Only the project owner can remove a collaborator.":
        "Only the project owner can remove a collaborator.",
    "Open and save the exact associated personal cloud Original before preparing it.": "Open and save the exact associated personal cloud Original before preparing it.",
    "Open and save the family Original first.":
        "Open and save the family Original first.",
    "Open before preparing": "Open before preparing",
    "Open cloud project {name}, {metadataSummary}":
        "Open cloud project {name}, {metadataSummary}",
    "Open demo project {name}": "Open demo project {name}",
    "Open in Finder": "Open in Finder",
    "Open latest": "Open latest",
    "Open project": "Open project",
    "Open project {name}, {accessibilitySubtitle}":
        "Open project {name}, {accessibilitySubtitle}",
    "Open recent project {name}": "Open recent project {name}",
    "Open remaining mixes": "Open remaining mixes",
    "Open the Original and resume Prepare for sharing to finish the saved family.": "Open the Original and resume Prepare for sharing to finish the saved family.",
    "Open the most recent preserved device draft as an independent copy? The shared cache and recovery files are kept.": "Open the most recent preserved device draft as an independent copy? The shared cache and recovery files are kept.",
    "Open the verified cloud version before preparing this Original.":
        "Open the verified cloud version before preparing this Original.",
    "Open this cloud Original on this device first. Its verified working revision will be used for preparation.": "Open this cloud Original on this device first. Its verified working revision will be used for preparation.",
    "Open to verify device access": "Open to verify device access",
    "Other published mixes are available in this song.":
        "Other published mixes are available in this song.",
    "Output": "Output",
    "Owned by {owner}": "Owned by {owner}",
    "Owner": "Owner",
    "Owner access cannot be removed.": "Owner access cannot be removed.",
    "Pending…": "Pending…",
    "People in this Project": "People in this Project",
    "Please sign in again to download this project.":
        "Please sign in again to download this project.",
    "Please sign in again to use project sharing.":
        "Please sign in again to use project sharing.",
    "Prepare for sharing": "Prepare for sharing",
    "Preparing Frozen mix…": "Preparing Frozen mix…",
    "Preparing a verified snapshot…": "Preparing a verified snapshot…",
    "Preparing cloud save…": "Preparing cloud save…",
    "Previous removal confirmed. Current access may have changed.":
        "Previous removal confirmed. Current access may have changed.",
    "Project Access": "Project Access",
    "Project BPM detected and set to": "Project BPM detected and set to",
    "Project access changed. Retry this save to confirm its outcome.":
        "Project access changed. Retry this save to confirm its outcome.",
    "Project access changed. Your device copy is kept.":
        "Project access changed. Your device copy is kept.",
    "Project access is unavailable. Please retry.":
        "Project access is unavailable. Please retry.",
    "Project actions": "Project actions",
    "Project assets changed while preparing. Retry.":
        "Project assets changed while preparing. Retry.",
    "Project invitation links are temporarily disabled.":
        "Project invitation links are temporarily disabled.",
    "Project link access is unavailable.":
        "Project link access is unavailable.",
    "Project link configuration changed. Please contact support.":
        "Project link configuration changed. Please contact support.",
    "Project links are disabled.": "Project links are disabled.",
    "Project links are not configured.": "Project links are not configured.",
    "Project opening was cancelled.": "Project opening was cancelled.",
    "Project opening was cancelled. Your draft is kept.":
        "Project opening was cancelled. Your draft is kept.",
    "Project options": "Project options",
    "Project session changed.": "Project session changed.",
    "Project sharing is not configured.": "Project sharing is not configured.",
    "Project sharing is temporarily disabled.":
        "Project sharing is temporarily disabled.",
    "Project sharing is temporarily unavailable.":
        "Project sharing is temporarily unavailable.",
    "Project sharing is unavailable. Please retry.":
        "Project sharing is unavailable. Please retry.",
    "Project sharing is unavailable. Retry to confirm its outcome.":
        "Project sharing is unavailable. Retry to confirm its outcome.",
    "Project sharing returned invalid data. Please retry.":
        "Project sharing returned invalid data. Please retry.",
    "Project sharing was cancelled.": "Project sharing was cancelled.",
    "Projects you open on this device appear here.":
        "Projects you open on this device appear here.",
    "Publish this Original and its saved Frozen mixes before inviting people. Preparing does not grant access.": "Publish this Original and its saved Frozen mixes before inviting people. Preparing does not grant access.",
    "Published members are kept. A Frozen mix still needs publication or local acknowledgement; retry preparation.": "Published members are kept. A Frozen mix still needs publication or local acknowledgement; retry preparation.",
    "Published project": "Published project",
    "Published to cloud.": "Published to cloud.",
    "Published. Newer local changes remain on this device.":
        "Published. Newer local changes remain on this device.",
    "Published. Reopen the project to refresh this editor’s cloud status.":
        "Published. Reopen the project to refresh this editor’s cloud status.",
    "Published; Retry to recover local sync metadata":
        "Published; Retry to recover local sync metadata",
    "Published; local member recovery needs Retry. Your candidate and receipt are kept.": "Published; local member recovery needs Retry. Your candidate and receipt are kept.",
    "Published; local sync metadata needs recovery":
        "Published; local sync metadata needs recovery",
    "Published; local sync metadata needs recovery.":
        "Published; local sync metadata needs recovery.",
    "Published; local sync metadata needs recovery. Retry Prepare for sharing.": "Published; local sync metadata needs recovery. Retry Prepare for sharing.",
    "Published; local sync metadata needs recovery. Retry to confirm.":
        "Published; local sync metadata needs recovery. Retry to confirm.",
    "Published; local sync metadata needs recovery. Retry to record the confirmed result.": "Published; local sync metadata needs recovery. Retry to record the confirmed result.",
    "Publishing cloud revision…": "Publishing cloud revision…",
    "Publishing mix {current} of {total}: {status}":
        "Publishing mix {current} of {total}: {status}",
    "Publishing mix {current} of {total}…":
        "Publishing mix {current} of {total}…",
    "Recent": "Recent",
    "Recent history is unavailable. Your projects are available in Browse.":
        "Recent history is unavailable. Your projects are available in Browse.",
    "Recipient caches cannot create cloud Originals.":
        "Recipient caches cannot create cloud Originals.",
    "Record target": "Record target",
    "Recording the published revision…": "Recording the published revision…",
    "Recover cloud save": "Recover cloud save",
    "Recover device draft": "Recover device draft",
    "Recover device drafts": "Recover device drafts",
    "Recover instead of cache": "Recover instead of cache",
    "Recover the first publication with the account that started it. Legacy upload is unavailable for this pending save.": "Recover the first publication with the account that started it. Legacy upload is unavailable for this pending save.",
    "Recovering Frozen mix…": "Recovering Frozen mix…",
    "Recovery was cancelled.": "Recovery was cancelled.",
    "Refresh Cloud to open the latest version. Your device work is kept.":
        "Refresh Cloud to open the latest version. Your device work is kept.",
    "Refresh access": "Refresh access",
    "Refresh link settings": "Refresh link settings",
    "Refresh people": "Refresh people",
    "Refresh request status": "Refresh request status",
    "Removal confirmed.": "Removal confirmed.",
    "Remove access": "Remove access",
    "Remove from view": "Remove from view",
    "Remove another device project before recovering this draft.":
        "Remove another device project before recovering this draft.",
    "Remove from Device": "Remove from Device",
    "Remove {value1} access for {label}?":
        "Remove {value1} access for {label}?",
    "Replace": "Replace",
    "Replace this link? The previous link will stop working. Direct invitations remain.": "Replace this link? The previous link will stop working. Direct invitations remain.",
    "Request Edit Access": "Request Edit Access",
    "Request access": "Request access",
    "Request again": "Request again",
    "Request review cancelled.": "Request review cancelled.",
    "Requests Edit access": "Requests Edit access",
    "Requests access": "Requests access",
    "Reserving cloud storage…": "Reserving cloud storage…",
    "Reset link": "Reset link",
    "Resize or collapse right panel": "Resize or collapse right panel",
    "Resolve cloud conflict": "Resolve cloud conflict",
    "Response too large": "Response too large",
    "Restricted": "Restricted",
    "Retry Frozen mix recovery": "Retry Frozen mix recovery",
    "Retry access change for {value1}": "Retry access change for {value1}",
    "Retry cloud families": "Retry cloud families",
    "Retry draft recovery": "Retry draft recovery",
    "Retry in {seconds}s.": "Retry in {seconds}s.",
    "Retry invitation": "Retry invitation",
    "Retry link action": "Retry link action",
    "Retry people list": "Retry people list",
    "Retry removal for {value1}": "Retry removal for {value1}",
    "Retry request": "Retry request",
    "Retry request list": "Retry request list",
    "Retry search": "Retry search",
    "Retry to confirm this cloud save. Your local work is kept.":
        "Retry to confirm this cloud save. Your local work is kept.",
    "Retry {decision} for {value1}": "Retry {decision} for {value1}",
    "Review Requests": "Review Requests",
    "Sample Buffer Size": "Sample Buffer Size",
    "Sample Rate": "Sample Rate",
    "Save a copy": "Save a copy",
    "Save an independent copy to keep editing.":
        "Save an independent copy to keep editing.",
    "Save an independent rendered copy to edit":
        "Save an independent rendered copy to edit",
    "Save an independent rendered copy to edit this project.":
        "Save an independent rendered copy to edit this project.",
    "Save project export": "Save project export",
    "Save to cloud": "Save to cloud",
    "Saved on this device": "Saved on this device",
    "Saving to cloud…": "Saving to cloud…",
    "Scroll timeline left": "Scroll timeline left",
    "Scroll timeline right": "Scroll timeline right",
    "Search instruments": "Search instruments",
    "Searching mixes…": "Searching mixes…",
    "Select an effect": "Select an effect",
    "Selected input device is not available.":
        "Selected input device is not available.",
    "Send invitation": "Send invitation",
    "Share project": "Share project",
    "Share your project, collab with others.":
        "Share your project, collab with others.",
    "Share | Export": "Share | Export",
    "Shared device recovery needs attention. Its files are kept.":
        "Shared device recovery needs attention. Its files are kept.",
    "Shared editing is not available in this build. Your local work is kept.": "Shared editing is not available in this build. Your local work is kept.",
    "Shared project": "Shared project",
    "Shared with Me": "Shared with Me",
    "Sharing was cancelled.": "Sharing was cancelled.",
    "Show demo project thumbnails": "Show demo project thumbnails",
    "Show demo projects as a list": "Show demo projects as a list",
    "Show in File Explorer": "Show in File Explorer",
    "Show in Files": "Show in Files",
    "Show mixes": "Show mixes",
    "Sign in again to continue this save.":
        "Sign in again to continue this save.",
    "Sign in to see projects shared with you.":
        "Sign in to see projects shared with you.",
    "Sign in to the account that owns this project to download it.":
        "Sign in to the account that owns this project to download it.",
    "Sign in to the account that started sharing this local project to recover its save. Your work is kept.": "Sign in to the account that started sharing this local project to recover its save. Your work is kept.",
    "Sign in to the account that started this cloud save to finish it. Your work is kept.": "Sign in to the account that started this cloud save to finish it. Your work is kept.",
    "Sign in to the account that started this cloud save to recover it. Your local work is kept.": "Sign in to the account that started this cloud save to recover it. Your local work is kept.",
    "Snap to grid": "Snap to grid",
    "Some mixes could not be searched.": "Some mixes could not be searched.",
    "Some mixes could not be searched. Loaded results are kept.":
        "Some mixes could not be searched. Loaded results are kept.",
    "Source Version History is available only to the Owner.":
        "Source Version History is available only to the Owner.",
    "Stop playback or recording and finish compatible-version preparation before saving to cloud.": "Stop playback or recording and finish compatible-version preparation before saving to cloud.",
    "Stop playback or recording before preparing the save.":
        "Stop playback or recording before preparing the save.",
    "Stop playback or recording first": "Stop playback or recording first",
    "Stop playback or recording, and finish compatibility preparation before uploading.": "Stop playback or recording, and finish compatibility preparation before uploading.",
    "Stop recording before changing audio device settings":
        "Stop recording before changing audio device settings",
    "Switch account": "Switch account",
    "System Default": "System Default",
    "System default": "System default",
    "System default input": "System default input",
    "Tempo and time settings": "Tempo and time settings",
    "The Frozen mix needs recovery. Your source and candidate are kept.":
        "The Frozen mix needs recovery. Your source and candidate are kept.",
    "The Original publication could not be confirmed. Retry this preparation.": "The Original publication could not be confirmed. Retry this preparation.",
    "The Owner declined your access request.":
        "The Owner declined your access request.",
    "The Owner declined your request. Current View access depends on sharing settings.": "The Owner declined your request. Current View access depends on sharing settings.",
    "The Owner family binding changed. Your mix is kept.":
        "The Owner family binding changed. Your mix is kept.",
    "The bundle was not uploaded. Retry this save.":
        "The bundle was not uploaded. Retry this save.",
    "The cache changed. Confirm recovery again.":
        "The cache changed. Confirm recovery again.",
    "The cloud download manifest was invalid. Please retry.":
        "The cloud download manifest was invalid. Please retry.",
    "The cloud project changed. Your local work is kept. Open latest, save a copy, or cancel.": "The cloud project changed. Your local work is kept. Open latest, save a copy, or cancel.",
    "The cloud project download was incomplete or corrupted. Please retry.":
        "The cloud project download was incomplete or corrupted. Please retry.",
    "The cloud save is still recovering. Your local work is kept; retry opening shortly.": "The cloud save is still recovering. Your local work is kept; retry opening shortly.",
    "The cloud upload returned invalid data. Your local work is kept.":
        "The cloud upload returned invalid data. Your local work is kept.",
    "The copy could not be opened. Your source work is kept.":
        "The copy could not be opened. Your source work is kept.",
    "The device cache changed. Confirm removal again.":
        "The device cache changed. Confirm removal again.",
    "The device copy could not be saved. Your source is kept.":
        "The device copy could not be saved. Your source is kept.",
    "The device copy was saved. Cloud opening needs Retry; both projects are kept.": "The device copy was saved. Cloud opening needs Retry; both projects are kept.",
    "The device draft changed. Its files are kept.":
        "The device draft changed. Its files are kept.",
    "The device draft could not be recovered. Its files are kept.":
        "The device draft could not be recovered. Its files are kept.",
    "The download expired. Please retry.":
        "The download expired. Please retry.",
    "The draft association changed. Its files are kept.":
        "The draft association changed. Its files are kept.",
    "The draft changed while preserving work. Retry.":
        "The draft changed while preserving work. Retry.",
    "The draft exceeds safe recovery limits. Its files are kept.":
        "The draft exceeds safe recovery limits. Its files are kept.",
    "The draft state does not match this cache.":
        "The draft state does not match this cache.",
    "The draft was recovered. Device cache cleanup will retry on reopening.": "The draft was recovered. Device cache cleanup will retry on reopening.",
    "The editor is not ready to save.": "The editor is not ready to save.",
    "The family binding changed. Saved work is kept.":
        "The family binding changed. Saved work is kept.",
    "The first-publication intent needs recovery. Local files are kept.":
        "The first-publication intent needs recovery. Local files are kept.",
    "The independent copy was created. Finish draft recovery before leaving this window.": "The independent copy was created. Finish draft recovery before leaving this window.",
    "The invitation changed. Start a new invitation.":
        "The invitation changed. Start a new invitation.",
    "The link is disabled. Enable it before copying.":
        "The link is disabled. Enable it before copying.",
    "The new mix needs verified local recovery.":
        "The new mix needs verified local recovery.",
    "The open project changed. Reopen it before sharing.":
        "The open project changed. Reopen it before sharing.",
    "The project bundle is too large.": "The project bundle is too large.",
    "The project contains too many or oversized assets.":
        "The project contains too many or oversized assets.",
    "The project has too many or oversized assets.":
        "The project has too many or oversized assets.",
    "The project list expired. Refresh to load it again.":
        "The project list expired. Refresh to load it again.",
    "The project owner’s cloud capacity or accounting prevents this save. Your device draft is kept.": "The project owner’s cloud capacity or accounting prevents this save. Your device draft is kept.",
    "The published snapshot can be shared. Local changes are uploaded only when you choose to save.": "The published snapshot can be shared. Local changes are uploaded only when you choose to save.",
    "The recorded publication needs authoritative recovery. Your receipt, bundle and local work are kept. Retry to check the same operation.": "The recorded publication needs authoritative recovery. Your receipt, bundle and local work are kept. Retry to check the same operation.",
    "The removal could not be confirmed. Refresh the people list.":
        "The removal could not be confirmed. Refresh the people list.",
    "The request timed out. Retry to confirm its outcome.":
        "The request timed out. Retry to confirm its outcome.",
    "The retained Frozen candidate needs recovery. Files are kept.":
        "The retained Frozen candidate needs recovery. Files are kept.",
    "The retained Frozen mix needs recovery. Files are kept; no new mix will be created.": "The retained Frozen mix needs recovery. Files are kept; no new mix will be created.",
    "The retained family preparation needs recovery. Files are kept.":
        "The retained family preparation needs recovery. Files are kept.",
    "The retained family preparation needs recovery. Its files are kept.":
        "The retained family preparation needs recovery. Its files are kept.",
    "The saved publication intent is unavailable. Local files are kept.":
        "The saved publication intent is unavailable. Local files are kept.",
    "The saved upload bundle is unavailable or changed. Local work is kept.": "The saved upload bundle is unavailable or changed. Local work is kept.",
    "The saved upload intent needs recovery. Local files are kept.":
        "The saved upload intent needs recovery. Local files are kept.",
    "The upload destination or bundle is not valid. Your work is kept.":
        "The upload destination or bundle is not valid. Your work is kept.",
    "The upload intent does not match this local project. Files are retained.": "The upload intent does not match this local project. Files are retained.",
    "This Original is not available for sharing under this account.":
        "This Original is not available for sharing under this account.",
    "This access action is unavailable on this server. Try again after the sharing service is updated.": "This access action is unavailable on this server. Try again after the sharing service is updated.",
    "This account already has a different access role. Change it in People in this Project.": "This account already has a different access role. Change it in People in this Project.",
    "This account already has {value1} access.":
        "This account already has {value1} access.",
    "This account cannot access the project. Sign in to the invited account or retry.": "This account cannot access the project. Sign in to the invited account or retry.",
    "This account cannot download this project.":
        "This account cannot download this project.",
    "This account cannot receive Edit access.":
        "This account cannot receive Edit access.",
    "This action is unavailable on this server. An update may be required.":
        "This action is unavailable on this server. An update may be required.",
    "This cloud identity is already in use. Your local work is kept; open the existing cloud version or save an independent copy.": "This cloud identity is already in use. Your local work is kept; open the existing cloud version or save an independent copy.",
    "This cloud project is no longer available.":
        "This cloud project is no longer available.",
    "This device copy changed. It was kept in View Only; save an independent copy before replacing it.": "This device copy changed. It was kept in View Only; save an independent copy before replacing it.",
    "This device could not create another row right now.":
        "This device could not create another row right now.",
    "This download path supports personal cloud Originals only.":
        "This download path supports personal cloud Originals only.",
    "This draft belongs to another cloud project.":
        "This draft belongs to another cloud project.",
    "This family exceeds the supported preparation inventory.":
        "This family exceeds the supported preparation inventory.",
    "This mix was deleted": "This mix was deleted",
    "This person’s access changed. Refresh and confirm again.":
        "This person’s access changed. Refresh and confirm again.",
    "This project exceeds the app’s safe bundle import limit (512 MiB).":
        "This project exceeds the app’s safe bundle import limit (512 MiB).",
    "This project is already opening. Please retry.":
        "This project is already opening. Please retry.",
    "This project is not available in the current cloud listing. Retry shortly; its Recent reference is kept.": "This project is not available in the current cloud listing. Retry shortly; its Recent reference is kept.",
    "This project is not ready for sharing in this build.":
        "This project is not ready for sharing in this build.",
    "This project link is disabled.": "This project link is disabled.",
    "This project link is no longer available.":
        "This project link is no longer available.",
    "This project needs a verified cloud publication before downloading.":
        "This project needs a verified cloud publication before downloading.",
    "This project needs a verified cloud publication before sharing.":
        "This project needs a verified cloud publication before sharing.",
    "This recovery belongs to another account.":
        "This recovery belongs to another account.",
    "This removes direct access. Anyone with an enabled View link may still view. Previously downloaded content may remain available.": "This removes direct access. Anyone with an enabled View link may still view. Previously downloaded content may remain available.",
    "This request changed. Refresh and confirm again.":
        "This request changed. Refresh and confirm again.",
    "This save could not be confirmed. Retry to check its outcome. Your local work is kept.": "This save could not be confirmed. Retry to check its outcome. Your local work is kept.",
    "This save exceeds your cloud storage limit.":
        "This save exceeds your cloud storage limit.",
    "This shared copy needs access verification. Its files have been kept.":
        "This shared copy needs access verification. Its files have been kept.",
    "This shared project is no longer available.":
        "This shared project is no longer available.",
    "This upload intent does not match its saved bundle. Your work is kept.": "This upload intent does not match its saved bundle. Your work is kept.",
    "Timeline scrollbar": "Timeline scrollbar",
    "Timeline tool": "Timeline tool",
    "Too many sharing requests. Please wait before retrying.":
        "Too many sharing requests. Please wait before retrying.",
    "Unavailable": "Unavailable",
    "Unavailable account": "Unavailable account",
    "Unsaved device changes": "Unsaved device changes",
    "Unsupported linked asset": "Unsupported linked asset",
    "Up to date in cloud": "Up to date in cloud",
    "Upload latest changes": "Upload latest changes",
    "Uploading verified snapshot…": "Uploading verified snapshot…",
    "Usage limits are not available in this local debug session. Production usage data is served through the LLM proxy.": "Usage limits are not available in this local debug session. Production usage data is served through the LLM proxy.",
    "Use the recipient’s unique username.":
        "Use the recipient’s unique username.",
    "View": "View",
    "View Only": "View Only",
    "View Only · Save a copy to keep editing":
        "View Only · Save a copy to keep editing",
    "View access": "View access",
    "View access granted": "View access granted",
    "Viewer downloads are disabled.": "Viewer downloads are disabled.",
    "You can play this mix. Use Save a copy to edit a rendered copy on this device.": "You can play this mix. Use Save a copy to edit a rendered copy on this device.",
    "You can undo everything after it runs.":
        "You can undo everything after it runs.",
    "Your device draft and its original cloud base were kept.":
        "Your device draft and its original cloud base were kept.",
    "Your device draft is kept. Open the latest cloud version or save an independent copy.": "Your device draft is kept. Open the latest cloud version or save an independent copy.",
    "Your device project limit is full. Replace this device cache with the recovered independent draft using the same slot? Cloud access is unchanged, and recovery files are kept.": "Your device project limit is full. Replace this device cache with the recovered independent draft using the same slot? Cloud access is unchanged, and recovery files are kept.",
    "Your local project changed while preparing. Retry.":
        "Your local project changed while preparing. Retry.",
    "Your local project limit has been reached.":
        "Your local project limit has been reached.",
    "Your local work is kept. Open the latest version to compare, or save an independent copy.": "Your local work is kept. Open the latest version to compare, or save an independent copy.",
    "Your previous request is closed. Current access is checked before a new request.": "Your previous request is closed. Current access is checked before a new request.",
    "Your session changed. Your draft is kept in device recovery.":
        "Your session changed. Your draft is kept in device recovery.",
    "approve": "approve",
    "decline": "decline",
    "mix": "mix",
    "mixes": "mixes",
    "project owner": "project owner",
    "samples": "samples",
    "{_progress}\nAny completed mixes are kept. Retry continues the unfinished preparation.": "{_progress}\nAny completed mixes are kept. Retry continues the unfinished preparation.",
    "{count} Projects": "{count} Projects",
    "{publishedMemberCount} {value1}{value2}{value3}":
        "{publishedMemberCount} {value1}{value2}{value3}",
    "{value1} access granted.": "{value1} access granted.",
  },
  "ko": {
    "This device copy is unavailable. Refresh your library and try again.": "이 기기의 프로젝트 사본을 사용할 수 없습니다. 라이브러리를 새로고침한 후 다시 시도하세요.",
    "Original opened with unavailable plugins disabled. Rendered audio is available for the full sound.": "사용할 수 없는 플러그인을 비활성화한 상태로 원본을 열었습니다. 전체 사운드를 들을 수 있는 렌더링된 오디오가 있습니다.",
    "Plugin audio": "플러그인 오디오",
    "This row was stemmed to audio because this device does not have: {plugins}.": "이 기기에 다음 플러그인이 없어 이 행을 오디오로 렌더링했습니다: {plugins}.",
    // Project plugin recovery and optional prepared playback.
    "Some plugins are unavailable. Their instruments are silent and effects are skipped. Your notes and settings are kept. See Project Settings for details.": "일부 플러그인을 사용할 수 없습니다. 해당 악기는 무음으로 재생되고 효과는 건너뜁니다. 노트와 설정은 유지됩니다. 자세한 내용은 프로젝트 설정에서 확인하세요.",
    "Details": "자세히",
    "Open Original": "원본 열기",
    "Listen to rendered audio": "렌더링된 오디오 듣기",
    "Edit the Original with unavailable plugins disabled.": "사용할 수 없는 플러그인을 비활성화한 상태로 원본을 편집합니다.",
    "Play the rendered audio. Editing requires a separate copy.": "렌더링된 오디오를 재생합니다. 편집하려면 별도의 사본이 필요합니다.",
    "Comments could not be saved. Try again.": "댓글을 저장하지 못했습니다. 다시 시도하세요.",
    "Rendered audio is out of date. Prepare it again on a device with the plugins.": "렌더링된 오디오가 최신 상태가 아닙니다. 플러그인이 있는 기기에서 다시 준비하세요.",
    "Could not open this audio view. Try again.": "이 오디오 보기를 열지 못했습니다. 다시 시도하세요.",
    "Prepare audio on a device with all of this project’s plugins.": "이 프로젝트의 모든 플러그인이 있는 기기에서 오디오를 준비하세요.",
    "Some instruments remain unavailable. Saved settings are kept.": "일부 악기를 아직 사용할 수 없습니다. 저장된 설정은 유지됩니다.",
    "Desktop plugins restored from the saved project snapshots.": "저장된 프로젝트 스냅샷에서 데스크톱 플러그인을 복원했습니다.",
    "Plugin restore retried. Remaining issues: {count}.": "플러그인 복원을 다시 시도했습니다. 남은 문제: {count}개.",
    "This instrument is unavailable on this device. Its MIDI notes and plugin settings are kept; it will stay silent until you choose an available instrument.": "이 기기에서는 이 악기를 사용할 수 없습니다. MIDI 노트와 플러그인 설정은 유지되며, 사용 가능한 악기를 선택할 때까지 무음으로 재생됩니다.",
    "Waiting to restore this instrument from the saved project.": "저장된 프로젝트에서 이 악기를 복원하기 위해 대기 중입니다.",
    "Instrument unavailable": "사용할 수 없는 악기",
    "{name} is silent on this device. MIDI notes and plugin settings are kept.": "이 기기에서는 {name}이(가) 무음으로 재생됩니다. MIDI 노트와 플러그인 설정은 유지됩니다.",
    "This plugin is unavailable on this device. Its settings are kept; audio passes through without it.": "이 기기에서는 이 플러그인을 사용할 수 없습니다. 설정은 유지되며 오디오는 이 효과 없이 통과합니다.",
    "Project Recovery": "프로젝트 복구",
    "No recovery or missing-asset notices for this session.": "이번 세션에는 복구 또는 누락된 파일에 관한 알림이 없습니다.",
    "Retry Desktop Plugin Restore": "데스크톱 플러그인 복원 재시도",
    "Instrument: {name}": "악기: {name}",
    "Row {row} FX: {name}": "{row}번 행 효과: {name}",
    "Master FX: {name}": "마스터 효과: {name}",
    "Row {row} FX Missing Plugin": "{row}번 행 효과 플러그인 누락",
    "Row {row} FX Restored Approximately": "{row}번 행 효과 일부 복원",
    "Master FX Missing Plugin": "마스터 효과 플러그인 누락",
    "Master FX Restored Approximately": "마스터 효과 일부 복원",
    "Instrument Plugin Missing": "악기 플러그인 누락",
    "Waiting to restore this plugin from the saved project.": "저장된 프로젝트에서 이 플러그인을 복원하기 위해 대기 중입니다.",
    "Restoring plugin from saved project state.": "저장된 프로젝트 상태에서 플러그인을 복원하는 중입니다.",
    "Retrying restore from saved project state.": "저장된 프로젝트 상태에서 복원을 다시 시도하는 중입니다.",
    "Retrying instrument restore from saved project state.": "저장된 프로젝트 상태에서 악기 복원을 다시 시도하는 중입니다.",
    "Restoring instrument from saved project state.": "저장된 프로젝트 상태에서 악기를 복원하는 중입니다.",
    "Restored successfully.": "복원했습니다.",
    "The instrument plugin could not be instantiated on this Mac.": "이 Mac에서 악기 플러그인을 불러오지 못했습니다.",
    "The plugin could not be instantiated on this Mac.": "이 Mac에서 플러그인을 불러오지 못했습니다.",
    "Plugin is quarantined after a previous crash during load. Use Retry to attempt loading it again.": "이전에 불러오는 중 오류가 발생해 플러그인을 격리했습니다. 다시 시도를 눌러 불러올 수 있습니다.",
    "The plugin loaded, but Mixroom could only restore exposed parameters instead of the full saved plugin chunk.": "플러그인을 불러왔지만 저장된 전체 상태 대신 사용 가능한 매개변수만 복원했습니다.",
    "The MIDI clip and saved plugin state were kept, but the live instrument could not be restored.": "MIDI 클립과 저장된 플러그인 상태는 유지되었지만 악기를 복원하지 못했습니다.",
    "Project opened: {notice}. See Project Settings for details.": "프로젝트를 열었습니다: {notice}. 자세한 내용은 프로젝트 설정에서 확인하세요.",
    "Project opened with {count} loading notices. See Project Settings for details.": "프로젝트를 열었습니다. 불러오기 알림이 {count}개 있습니다. 자세한 내용은 프로젝트 설정에서 확인하세요.",
    "This project belongs to another account, so it cannot be saved to this account’s cloud.": "이 프로젝트는 다른 계정의 것이므로 현재 계정의 클라우드에 저장할 수 없습니다.",
    "Saved on this device. This project belongs to another account, so it cannot be saved to this account’s cloud.": "이 기기에 저장되었습니다. 이 프로젝트는 다른 계정의 것이므로 현재 계정의 클라우드에 저장할 수 없습니다.",
    "Project belongs to another account": "다른 계정의 프로젝트",
    "You cannot save or share this project to the current account’s cloud. Sign in to the original account, or save a copy on this device to share from this account. The copy will not include the other account’s comments.": "이 프로젝트는 현재 계정의 클라우드에 저장하거나 공유할 수 없습니다. 원래 계정으로 로그인하거나 이 기기에 복사본을 저장해 현재 계정으로 공유하세요. 복사본에는 다른 계정의 댓글이 포함되지 않습니다.",
    "Another account started this cloud save, so you cannot finish or share it with this account. Sign in to that account, or save a copy on this device to share from this account. The copy will not include the other account’s comments.": "이 클라우드 저장은 다른 계정에서 시작되어 현재 계정으로 완료하거나 공유할 수 없습니다. 해당 계정으로 로그인하거나 이 기기에 복사본을 저장해 현재 계정으로 공유하세요. 복사본에는 다른 계정의 댓글이 포함되지 않습니다.",
    "Comments are unavailable because another account started this cloud save.": "다른 계정에서 이 클라우드 저장을 시작했기 때문에 댓글을 사용할 수 없습니다.",
    "Comments are unavailable because this project belongs to another account.": "이 프로젝트는 다른 계정의 것이므로 댓글을 사용할 수 없습니다.",
    "Learn more": "자세히 보기",
    "Cloud save started by another account": "다른 계정에서 시작한 클라우드 저장",
    "A cloud save for this project was started under another account. Sign in to that account to finish it, or save a separate copy on this device. Comments from the other account will not be included.": "이 프로젝트의 클라우드 저장은 다른 계정에서 시작되었습니다. 완료하려면 해당 계정으로 로그인하거나 이 기기에 별도 복사본을 저장하세요. 다른 계정의 댓글은 포함되지 않습니다.",
    "This cloud save was started under another account, so it cannot be completed or shared with this account. Sign in to the original account or save a separate copy on this device. Comments from the other account will not be included.": "이 클라우드 저장은 다른 계정에서 시작되어 현재 계정으로 완료하거나 공유할 수 없습니다. 원래 계정으로 로그인하거나 이 기기에 별도 복사본을 저장하세요. 다른 계정의 댓글은 포함되지 않습니다.",
    "A cloud save for this project was started under another account and cannot be completed with this account.": "이 프로젝트의 클라우드 저장은 다른 계정에서 시작되어 현재 계정으로 완료할 수 없습니다.",
    "Saved on this device. A cloud save for this project was started under another account and cannot be completed with this account.": "이 기기에 저장되었습니다. 이 프로젝트의 클라우드 저장은 다른 계정에서 시작되어 현재 계정으로 완료할 수 없습니다.",
    "Project linked to another account": "다른 계정에 연결된 프로젝트",
    "This project is linked to another account. Sign in to that account to save or share it in the cloud, or save a separate copy on this device. Comments from the other account will not be included.": "이 프로젝트는 다른 계정에 연결되어 있습니다. 클라우드에 저장하거나 공유하려면 해당 계정으로 로그인하거나, 이 기기에 별도 복사본을 저장하세요. 다른 계정의 댓글은 포함되지 않습니다.",
    "Comments unavailable · Learn more": "댓글을 사용할 수 없음 · 자세히 보기",
    "This project is linked to another account, so it cannot be saved to this account’s cloud.": "이 프로젝트는 다른 계정에 연결되어 있어 현재 계정의 클라우드에 저장할 수 없습니다.",
    "Saved on this device. This project is linked to another account, so it cannot be saved to this account’s cloud.": "이 기기에 저장되었습니다. 이 프로젝트는 다른 계정에 연결되어 있어 현재 계정의 클라우드에 저장할 수 없습니다.",
    "The copy could not be saved. Your original project is unchanged.": "복사본을 저장하지 못했습니다. 원본 프로젝트는 변경되지 않았습니다.",
    "This project cannot be copied from its listen-only version.": "듣기 전용 버전에서는 프로젝트를 복사할 수 없습니다.",
    "Saved a separate copy: {name}": "별도 복사본 저장됨: {name}",
    "Loading locations…": "위치를 불러오는 중…",
    "Could not load locations. Retry": "위치를 불러오지 못했습니다. 다시 시도",
    "Choose a version": "버전 선택",
    "Saved to cloud": "클라우드에 저장됨",
    "This project changed on this device and in the cloud. Your device copy is saved. Open the cloud version, or save your changes as a separate project.": "이 프로젝트는 기기와 클라우드에서 각각 변경되었습니다. 기기의 작업 내용은 저장되어 있습니다. 클라우드 버전을 열거나 기기의 변경 사항을 별도 프로젝트로 저장하세요.",
    "Free Local Projects: {count} of {limit} used": "무료 로컬 프로젝트: {count}/{limit}개 사용",
    "Access to this space has expired. Contact your school or studio administrator to restore it.": "이 공간의 이용 기간이 만료되었습니다. 이용을 재개하려면 학교 또는 스튜디오 관리자에게 문의하세요.",
    "Editing is paused for this space. Ask your school or studio administrator to check its subscription or access.": "이 공간에서는 현재 편집할 수 없습니다. 학교 또는 스튜디오 관리자에게 구독 또는 접근 권한을 확인해 달라고 요청하세요.",
    "You have view-only access to this space. Contact your school or studio administrator if you need to edit.": "이 공간은 보기만 가능합니다. 편집이 필요하면 학교 또는 스튜디오 관리자에게 문의하세요.",
    "All locations": "모든 위치",
    "Location": "위치",
    "Create project in": "프로젝트 저장 위치",
    "This location is no longer available.": "이 위치는 더 이상 사용할 수 없습니다.",

    "My Projects": "내 프로젝트",
    "Add projects": "프로젝트 추가",
    "Sync failed · Retry": "동기화 실패 · 다시 시도",
    "Saved on this device · Cloud save pending": "이 기기에 저장됨 · 클라우드 저장 대기 중",
    "Saved on this device · Cloud project limit reached": "이 기기에 저장됨 · 클라우드 프로젝트 수 한도에 도달함",
    "Saved on this device · Cloud storage full": "이 기기에 저장됨 · 클라우드 저장 공간이 가득 참",
    "Saved on this device · Cloud save paused": "이 기기에 저장됨 · 클라우드 저장 일시 중지됨",
    "Download to open": "다운로드하여 열기",
    "Delete Project": "프로젝트 삭제",
    "Last saved to cloud": "마지막 클라우드 저장",
    "Storage": "저장 공간",
    "Free up device space. Your projects stay in the cloud.": "기기 공간을 확보하세요. 프로젝트는 클라우드에 유지됩니다.",
    "Sync before removing from this device.": "이 기기에서 제거하려면 먼저 동기화하세요.",
    "No projects on this device.": "이 기기에 프로젝트가 없습니다.",
    "Could not load cloud projects. Retry": "클라우드 프로젝트를 불러오지 못했습니다. 다시 시도",
    "Connect to the cloud before deleting this project.": "프로젝트를 삭제하려면 클라우드에 연결하세요.",
    "Local files and history for “{name}” will be removed. The cloud copy stays in your library. Download it again to open it.": "“{name}”의 로컬 파일과 기록을 삭제합니다. 클라우드 사본은 라이브러리에 유지됩니다. 열려면 다시 다운로드하세요.",
    "Delete {count} projects from your library and cloud across devices?": "모든 기기의 라이브러리와 클라우드에서 프로젝트 {count}개를 삭제할까요?",
    "Only the Owner can rename a cloud project.": "소유자만 클라우드 프로젝트 이름을 변경할 수 있습니다.",
    "Project renamed in cloud. The device title could not be updated.": "클라우드 프로젝트 이름을 변경했지만 기기의 이름은 업데이트하지 못했습니다.",
    "Preparing to share…": "공유 준비 중…",
    "Preparing audio for sharing…": "공유용 오디오 준비 중…",
    "On devices missing plugins, the affected instruments are silent and effects are skipped. Prepare audio to share the full sound.": "플러그인이 없는 기기에서는 해당 악기가 무음으로 재생되고 효과는 건너뜁니다. 원래 사운드를 공유하려면 오디오를 준비하세요.",
    "Sharing preparation could not be recorded on this device. Check available storage, then retry. Your local work and any completed publications are kept.": "이 기기에 공유 준비 정보를 기록하지 못했습니다. 여유 저장 공간을 확인한 후 다시 시도하세요. 기기의 작업과 이미 게시된 내용은 보존됩니다.",
    "The project could not be packaged. Check the project files and available device storage, then try again. Your local work is kept.": "프로젝트를 패키징하지 못했습니다. 프로젝트 파일과 기기의 여유 저장 공간을 확인한 후 다시 시도하세요. 기기의 작업은 보존됩니다.",
    "This project contains unsupported or damaged data. Open and save it, then try sharing again. Your local work is kept.": "이 프로젝트에 지원되지 않거나 손상된 데이터가 있습니다. 프로젝트를 열고 저장한 후 다시 공유해 보세요. 기기의 작업은 보존됩니다.",
    " · Opening…": " · 여는 중…",
    " · Owner": " · 소유자",
    " · Saving to cloud…": " · 클라우드에 저장 중…",
    "A Viewer source cannot be published.": "보기 전용 프로젝트는 게시할 수 없습니다.",
    "A cloud save is finishing. Retry Remove from Device after it completes.":
        "클라우드 저장 중입니다. 완료 후 기기에서 제거를 다시 시도하세요.",
    "A cloud save is finishing. Your device draft is kept. Try again when it completes.":
        "클라우드 저장 중입니다. 기기 초안은 보존됩니다. 완료 후 다시 시도하세요.",
    "A cloud save is in progress. Wait before preparing another.":
        "클라우드 저장 중입니다. 완료된 후 다음 저장을 준비하세요.",
    "A cloud save is still finishing. Retry opening this project after it completes.":
        "클라우드 저장 중입니다. 완료 후 프로젝트를 다시 여세요.",
    "A family member advanced its working base during preparation. Its work is kept.":
        "준비 중 믹스의 기준 버전이 변경되었습니다. 작업은 보존됩니다.",
    "A newer cloud revision is available": "새 클라우드 버전이 있습니다",
    "A newer cloud revision is available · Device draft kept":
        "새 클라우드 버전 있음 · 기기 초안 보존됨",
    "A newer cloud revision is available. Your device draft and its working base are kept.":
        "새 클라우드 버전이 있습니다. 기기 초안과 기준 버전은 유지됩니다.",
    "A newer cloud version exists": "새 클라우드 버전이 있습니다",
    "A retained family member has an invalid binding. Files are kept.":
        "보관된 믹스의 연결 정보가 올바르지 않습니다. 파일은 보존됩니다.",
    "A saved Frozen mix has a different cloud association. Its content is kept.":
        "저장된 Frozen 믹스가 다른 클라우드 프로젝트에 연결되어 있습니다. 콘텐츠는 보존됩니다.",
    "A saved family member changed identity. Its content is kept.":
        "저장된 믹스의 식별 정보가 변경되었습니다. 콘텐츠는 보존됩니다.",
    "AI prompt": "AI 프롬프트",
    "Access change confirmed. Refreshing current access.":
        "권한 변경이 확인되었습니다. 현재 권한을 확인합니다.",
    "Access changed · Retry draft recovery": "권한 변경됨 · 초안 복구 재시도",
    "Access changed · Save a copy to keep editing": "권한 변경됨 · 계속 편집하려면 복사본 저장",
    "Access changed. Device cache protection needs recovery; its files are kept.":
        "권한이 변경되었습니다. 기기 복사본의 보호 정보 복구가 필요합니다. 파일은 보존됩니다.",
    "Access check unavailable · Device work kept · Retry Refresh access":
        "권한 확인 불가 · 기기 작업 보존됨 · 권한 새로 확인 재시도",
    "Access check unavailable · Refresh access to retry":
        "권한 확인 불가 · 권한 새로 확인으로 재시도",
    "Access checking timed out.": "권한 확인 시간이 초과되었습니다.",
    "Access checking was cancelled.": "권한 확인이 취소되었습니다.",
    "Access could not be verified · Refresh access to retry":
        "권한을 확인하지 못함 · 권한 새로 확인으로 재시도",
    "Access could not be verified. Sign in to the invited account or retry. Your device work is kept.":
        "접근 권한을 확인하지 못했습니다. 초대받은 계정으로 로그인하거나 다시 시도하세요. 기기의 작업은 보존됩니다.",
    "Access request cancelled.": "접근 권한 요청이 취소되었습니다.",
    "Access verified": "권한 확인됨",
    "Access was granted. Reopen the project to verify and use it.":
        "권한이 부여되었습니다. 프로젝트를 다시 열어 확인하고 사용하세요.",
    "Add an audio clip before detecting project BPM.":
        "프로젝트 BPM을 감지하려면 먼저 오디오 클립을 추가하세요.",
    "All channels": "모든 채널",
    "An access request is already pending.": "이미 대기 중인 권한 요청이 있습니다.",
    "An audio asset changed while preparing this save. Retry.":
        "저장을 준비하는 동안 오디오 파일이 변경되었습니다. 다시 시도하세요.",
    "An audio asset required by this snapshot is missing. Your local work is kept.":
        "이 스냅샷에 필요한 오디오 파일이 없습니다. 기기 작업은 보존됩니다.",
    "Anyone with the link": "링크가 있는 모든 사용자",
    "Anyone with the link can view after signing in. Edit requires direct access.":
        "링크가 있는 사용자는 로그인 후 볼 수 있습니다. 편집하려면 직접 권한을 받아야 합니다.",
    "Approve": "승인",
    "Ask the Owner for access to this project.": "소유자에게 프로젝트 접근 권한을 요청하세요.",
    "Ask the Owner for permission to edit this project.":
        "소유자에게 프로젝트 편집 권한을 요청하세요.",
    "Audio Routing": "오디오 라우팅",
    "Authenticated cloud downloads are disabled.":
        "인증된 클라우드 다운로드가 비활성화되어 있습니다.",
    "Authenticated cloud downloads are not configured.":
        "인증된 클라우드 다운로드가 설정되지 않았습니다.",
    "Authenticated cloud downloads are temporarily disabled. Your local project is still available.":
        "클라우드 다운로드가 일시적으로 비활성화되었습니다. 기기 프로젝트는 계속 사용할 수 있습니다.",
    "Auto Detect Project BPM": "프로젝트 BPM 자동 감지",
    "Auto cloud saves": "자동 클라우드 저장",
    "Auto deferred": "자동 저장 대기",
    "Auto paused": "자동 저장 일시 중지",
    "Auto retrying": "자동 저장 재시도 중",
    "Auto save deferred until the editor is ready.":
        "편집기 준비가 완료될 때까지 자동 저장이 대기합니다.",
    "Auto save deferred.": "자동 저장이 대기 중입니다.",
    "Bleed risk is low for the current route.":
        "현재 경로에서는 재생음이 녹음에 섞일 위험이 낮습니다.",
    "Bleed risk: speaker playback may be captured by the recording input.":
        "재생음 혼입 주의: 스피커 소리가 녹음 입력에 들어갈 수 있습니다.",
    "Browse": "둘러보기",
    "Browse source": "탐색 위치",
    "Cached access refresh timed out.": "기기 복사본의 권한 확인 시간이 초과되었습니다.",
    "Can Edit": "편집 가능",
    "Cancel cloud save": "클라우드 저장 취소",
    "Cancel upload": "업로드 취소",
    "Cancellation unconfirmed · Retry to check the same save":
        "취소 미확인 · 같은 저장을 재시도하여 확인",
    "Change access": "권한 변경",
    "Change {value1} from {value2} to {value3} access?":
        "{value1}님의 권한을 {value2}에서 {value3}(으)로 변경할까요?",
    "Channel": "채널",
    "Checking access…": "권한 확인 중…",
    "Checking cloud save…": "클라우드 저장 확인 중…",
    "Choose Approve or Decline for this project.":
        "이 프로젝트에 대해 승인 또는 거절을 선택하세요.",
    "Choose View or Edit access.": "보기 또는 편집 권한을 선택하세요.",
    "Choose a collaborator’s View or Edit access.":
        "공동 작업자의 보기 또는 편집 권한을 선택하세요.",
    "Clear search": "검색 지우기",
    "Cloud access could not be refreshed. Opened this device copy in View Only.":
        "클라우드 권한을 확인하지 못했습니다. 기기 복사본을 보기 전용으로 열었습니다.",
    "Cloud access could not be refreshed. This device draft uses your last verified Edit access; changes stay on this device.":
        "클라우드 권한을 확인하지 못했습니다. 마지막으로 확인된 편집 권한을 사용하며 변경 사항은 이 기기에만 저장됩니다.",
    "Cloud access is temporarily unavailable. Please retry.":
        "일시적으로 클라우드에 접근할 수 없습니다. 다시 시도하세요.",
    "Cloud access removed · Save a copy to keep editing":
        "클라우드 권한 제거됨 · 계속 편집하려면 복사본 저장",
    "Cloud authorization failed. Please retry.": "클라우드 인증에 실패했습니다. 다시 시도하세요.",
    "Cloud download URL was not returned.": "클라우드 다운로드 주소를 받지 못했습니다.",
    "Cloud download failed. Please retry.": "클라우드 다운로드에 실패했습니다. 다시 시도하세요.",
    "Cloud download metadata did not match. Please retry.":
        "클라우드 다운로드 정보가 일치하지 않습니다. 다시 시도하세요.",
    "Cloud downloads are temporarily disabled.": "클라우드 다운로드가 일시적으로 비활성화되었습니다.",
    "Cloud downloads are temporarily disabled. Opened the copy on this device.":
        "클라우드 다운로드가 일시적으로 비활성화되어 기기 복사본을 열었습니다.",
    "Cloud families could not be loaded. Retry.":
        "클라우드 프로젝트 모음을 불러오지 못했습니다. 다시 시도하세요.",
    "Cloud opening was cancelled. Please try again.":
        "클라우드 프로젝트 열기가 취소되었습니다. 다시 시도하세요.",
    "Cloud project": "클라우드 프로젝트",
    "Cloud project changed": "클라우드 프로젝트 변경됨",
    "Cloud publication could not be confirmed. Your work is kept. Retry to check its outcome.":
        "클라우드 게시 결과를 확인하지 못했습니다. 작업은 보존됩니다. 다시 시도하여 결과를 확인하세요.",
    "Cloud publication is disabled. Your work is kept.":
        "클라우드 게시가 비활성화되었습니다. 작업은 보존됩니다.",
    "Cloud publication is temporarily disabled. Your local work is kept.":
        "클라우드 게시가 일시적으로 비활성화되었습니다. 기기 작업은 보존됩니다.",
    "Cloud publication returned invalid data. Retry this save.":
        "클라우드 게시 응답이 올바르지 않습니다. 이 저장을 다시 시도하세요.",
    "Cloud response timed out.": "클라우드 응답 시간이 초과되었습니다.",
    "Cloud save cancelled · Device draft kept": "클라우드 저장 취소됨 · 기기 초안 보존됨",
    "Cloud save could not be confirmed. Retry the same save.":
        "클라우드 저장을 확인하지 못했습니다. 같은 저장을 다시 시도하세요.",
    "Cloud save could not be confirmed. Your work is kept.":
        "클라우드 저장을 확인하지 못했습니다. 작업은 보존됩니다.",
    "Cloud save deferred until playback or recording stops.":
        "재생 또는 녹음이 중지될 때까지 클라우드 저장이 대기합니다.",
    "Cloud save mode unavailable · Device draft kept":
        "클라우드 저장 모드 사용 불가 · 기기 초안 보존됨",
    "Cloud save needs confirmation · Recover save": "클라우드 저장 확인 필요 · 저장 복구",
    "Cloud save unavailable. Your device draft is kept.":
        "클라우드 저장을 사용할 수 없습니다. 기기 초안은 보존됩니다.",
    "Cloud saving is disabled. Your device draft and upload intent are kept.":
        "클라우드 저장이 비활성화되었습니다. 기기 초안과 업로드 복구 정보는 보존됩니다.",
    "Cloud storage accounting needs preparation. Your local work is kept; please contact support.":
        "클라우드 저장 공간 집계 준비가 필요합니다. 기기 작업은 보존됩니다. 고객 지원에 문의하세요.",
    "Cloud updates paused": "클라우드 업데이트 일시 중지",
    "Cloud upload URL was not returned.": "클라우드 업로드 주소를 받지 못했습니다.",
    "Collapse mixes": "믹스 접기",
    "Copy invitation link": "초대 링크 복사",
    "Could not apply audio device settings": "오디오 장치 설정을 적용하지 못했습니다",
    "Could not detect project BPM.": "프로젝트 BPM을 감지하지 못했습니다.",
    "Could not load shared projects. Please retry.":
        "공유 프로젝트를 불러오지 못했습니다. 다시 시도하세요.",
    "Could not open shared project": "공유 프로젝트를 열지 못했습니다",
    "Could not open this shared project. Please retry.":
        "이 공유 프로젝트를 열지 못했습니다. 다시 시도하세요.",
    "Could not retain the project destination.": "프로젝트의 열기 대상을 보관하지 못했습니다.",
    "Could not show the saved export.": "저장된 내보내기 파일을 표시하지 못했습니다.",
    "Could not verify project sharing. Please retry.":
        "프로젝트 공유를 확인하지 못했습니다. 다시 시도하세요.",
    "Create Frozen mix in shared project": "공유 프로젝트에 Frozen 믹스 만들기",
    "Current Edit access is required to create a shared Frozen mix.":
        "공유 Frozen 믹스를 만들려면 현재 편집 권한이 필요합니다.",
    "Current access does not need this request. Refresh access.":
        "현재 권한으로는 이 요청이 필요하지 않습니다. 권한을 새로 확인하세요.",
    "Current compatible audio is required. Open this project with its plugins and prepare it first.":
        "최신 호환 오디오가 필요합니다. 필요한 플러그인이 있는 환경에서 프로젝트를 열고 먼저 준비하세요.",
    "Current project access could not be verified. Your draft is kept.":
        "현재 프로젝트 권한을 확인하지 못했습니다. 초안은 보존됩니다.",
    "Decision confirmed. The list reflects current requests.":
        "처리 결과가 확인되었습니다. 현재 요청 목록을 표시합니다.",
    "Decline": "거절",
    "Decline the request from": "다음 사용자의 요청 거절:",
    "Decline the request from {name}?": "{name}님의 요청을 거절할까요?",
    "Delete this mix": "이 믹스 삭제",
    "Delete this mix from cloud?": "클라우드에서 이 믹스를 삭제할까요?",
    "Delete whole song": "곡 전체 삭제",
    "Delete whole song from cloud?": "클라우드에서 곡 전체를 삭제할까요?",
    "Deleted from cloud; Recent cleanup needs Retry. Device files are kept.":
        "클라우드에서 삭제되었습니다. 최근 항목 정리를 다시 시도해야 합니다. 기기 파일은 보존됩니다.",
    "Demo": "데모",
    "Demos": "데모",
    "Detecting project BPM...": "프로젝트 BPM 감지 중…",
    "Device copy needs recovery": "기기 복사본 복구 필요",
    "Device draft": "기기 초안",
    "Device draft kept": "기기 초안 보존됨",
    "Device sync needs recovery": "기기 동기화 복구 필요",
    "Disable link": "링크 비활성화",
    "Disable this link? People without direct access will no longer be able to download or request access.":
        "링크를 비활성화할까요? 직접 권한이 없는 사용자는 더 이상 다운로드하거나 권한을 요청할 수 없습니다.",
    "Draft assets changed while preserving work. Retry.":
        "작업을 보존하는 동안 초안 파일이 변경되었습니다. 다시 시도하세요.",
    "Draft backup changed. Files are kept.": "초안 백업이 변경되었습니다. 파일은 보존됩니다.",
    "Draft destination changed. Files are kept.":
        "초안의 저장 위치가 변경되었습니다. 파일은 보존됩니다.",
    "Draft recovery failed; keep this window open and retry recovery.":
        "초안 복구에 실패했습니다. 창을 열어 둔 채 복구를 다시 시도하세요.",
    "Draft replacement binding changed. Files are kept.":
        "초안 교체 연결 정보가 변경되었습니다. 파일은 보존됩니다.",
    "Draft replacement is incomplete. Files are kept.":
        "초안 교체가 완료되지 않았습니다. 파일은 보존됩니다.",
    "Draft replacement outcome is uncertain. Files are kept.":
        "초안 교체 결과가 불확실합니다. 파일은 보존됩니다.",
    "Draft restore is uncertain. Files are kept.":
        "초안 복원 결과가 불확실합니다. 파일은 보존됩니다.",
    "Edit": "편집",
    "Edit access": "편집 권한",
    "Edit access available · Reopen the project to verify it":
        "편집 권한 사용 가능 · 프로젝트를 다시 열어 확인",
    "Edit access changed. Private draft recovery needs attention; the source stays protected.":
        "편집 권한이 변경되었습니다. 개인 초안 복구가 필요합니다. 원본은 보호됩니다.",
    "Edit access granted": "편집 권한이 부여되었습니다",
    "Edit access is no longer available. Your device draft is kept; save an independent copy.":
        "더 이상 편집 권한이 없습니다. 기기 초안은 보존됩니다. 독립 복사본을 저장하세요.",
    "Edit access is no longer available. Your draft is kept; save an independent copy to continue editing.":
        "더 이상 편집 권한이 없습니다. 초안은 보존됩니다. 편집을 계속하려면 독립 복사본을 저장하세요.",
    "Edit access is unavailable": "편집 권한을 사용할 수 없습니다",
    "Edit access is unavailable in this build.": "이 버전에서는 편집 권한을 사용할 수 없습니다.",
    "Edit access request pending": "편집 권한 요청 대기 중",
    "Edit access requests are unavailable in this build.":
        "이 버전에서는 편집 권한을 요청할 수 없습니다.",
    "Edit invitations are unavailable in this build.":
        "이 버전에서는 편집 초대를 사용할 수 없습니다.",
    "Editing and future cloud saves will stop when access is checked. Downloaded work may remain.":
        "권한 확인 시 편집과 이후 클라우드 저장이 중지됩니다. 다운로드한 작업은 남아 있을 수 있습니다.",
    "Editor Auto saving is disabled. Your device draft is kept.":
        "편집자의 자동 저장이 비활성화되었습니다. 기기 초안은 보존됩니다.",
    "Editor cloud saving is temporarily disabled. Your device draft is kept.":
        "편집자의 클라우드 저장이 일시적으로 비활성화되었습니다. 기기 초안은 보존됩니다.",
    "Enable link": "링크 활성화",
    "Enable the link before copying.": "복사하려면 먼저 링크를 활성화하세요.",
    "Enter a username or email address.": "사용자 이름 또는 이메일 주소를 입력하세요.",
    "Enter a valid username or email.": "올바른 사용자 이름 또는 이메일을 입력하세요.",
    "Export again": "다시 내보내기",
    "Export audio": "오디오 내보내기",
    "Export progress": "내보내기 진행 상황",
    "Export project": "프로젝트 내보내기",
    "Export your project into WAV, MP3, FLAC, etc.":
        "프로젝트를 WAV, MP3, FLAC 등의 형식으로 내보내세요.",
    "Finish Prepare for sharing or Retry before opening the cloud publication. Your local work is available on this device.":
        "공유 준비를 마치거나 재시도한 후 클라우드 버전을 여세요. 기기 작업은 이 기기에서 사용할 수 있습니다.",
    "Finish access checking or retry draft recovery before saving a copy.":
        "복사본을 저장하기 전에 권한 확인을 마치거나 초안 복구를 다시 시도하세요.",
    "Finish compatible-version preparation first": "호환 버전 준비를 먼저 완료하세요",
    "Finish draft recovery before leaving this window.":
        "이 창을 떠나기 전에 초안 복구를 완료하세요.",
    "Finish draft recovery before saving a copy.": "복사본을 저장하기 전에 초안 복구를 완료하세요.",
    "Finish or cancel the pending first publication before renaming or removing this project. Your local work is kept.":
        "프로젝트 이름 변경 또는 제거 전에 대기 중인 첫 게시를 완료하거나 취소하세요. 기기 작업은 보존됩니다.",
    "Finish or cancel the cloud save before renaming or removing this project. Your work is kept.":
        "프로젝트 이름을 바꾸거나 제거하기 전에 클라우드 저장을 완료하거나 취소하세요. 작업은 보존됩니다.",
    "Finish or recover the cloud save before renaming this project. Your work is kept.":
        "이름을 변경하기 전에 클라우드 저장을 마치거나 복구하세요. 작업은 보존됩니다.",
    "Finish the retained family preparation first.":
        "보관된 프로젝트 모음의 공유 준비를 먼저 마치세요.",
    "Frozen mix recovered on this device. Your unsaved source work remains open.":
        "이 기기에 Frozen 믹스를 복구했습니다. 저장되지 않은 원본 작업은 열린 상태로 유지됩니다.",
    "Grant {role} access to {name}?": "{name}님에게 {role} 권한을 부여할까요?",
    "Grant {value1} access to": "{value1} 권한 부여:",
    "Importing recording…": "녹음 가져오는 중…",
    "Input": "입력",
    "Input monitoring": "입력 모니터링",
    "Invalid cloud group identity.": "클라우드 그룹 정보를 확인할 수 없습니다.",
    "Invalid cloud group response.": "클라우드 그룹 응답을 확인할 수 없습니다.",
    "Invalid cloud save intent.": "보관된 클라우드 저장 정보를 확인할 수 없습니다.",
    "Invalid draft recovery": "기기 초안 복구 정보를 확인할 수 없습니다",
    "Invalid draft recovery time": "초안 복구 시간을 확인할 수 없습니다",
    "Invalid draft replacement. Files are kept.": "초안을 교체할 수 없습니다. 파일은 보관됩니다.",
    "Invalid link outcome.": "링크 작업 결과를 확인할 수 없습니다.",
    "Invalid manifest": "다운로드 정보를 확인할 수 없습니다",
    "Invalid project destination.": "프로젝트 열기 대상이 올바르지 않습니다.",
    "Invalid project link.": "올바르지 않은 프로젝트 링크입니다.",
    "Invalid recovery": "복구 정보를 확인할 수 없습니다",
    "Invalid request status.": "요청 상태를 확인할 수 없습니다.",
    "Invalid shared Frozen destination.": "공유 Frozen 믹스의 저장 위치를 확인할 수 없습니다.",
    "Invalid shared access provenance.": "공유 접근 권한 정보를 확인할 수 없습니다.",
    "Invalid transfer": "전송 정보를 확인할 수 없습니다",
    "Invitation confirmed. Current access may have changed since this invitation.":
        "초대가 확인되었습니다. 초대 이후 현재 권한이 변경되었을 수 있습니다.",
    "Invitation link copied.": "초대 링크를 복사했습니다.",
    "Last opened : {time}": "최근 열기: {time}",
    "Link action cancelled.": "링크 작업이 취소되었습니다.",
    "Link disabled. Direct invitations keep their permissions.":
        "링크가 비활성화되었습니다. 직접 초대받은 사용자의 권한은 유지됩니다.",
    "Link settings changed. Refresh and confirm again.":
        "링크 설정이 변경되었습니다. 새로고침 후 다시 확인하세요.",
    "Link settings changed. Review the current settings and confirm again.":
        "링크 설정이 변경되었습니다. 현재 설정을 검토하고 다시 확인하세요.",
    "Link settings confirmed.": "링크 설정을 확인했습니다.",
    "Linked recovery asset": "연결된 복구 에셋은 사용할 수 없습니다",
    "Live mic monitoring is enabled for the current route.":
        "현재 경로에서 실시간 마이크 모니터링이 켜져 있습니다.",
    "Live mic monitoring is off for the current route.":
        "현재 경로에서 실시간 마이크 모니터링이 꺼져 있습니다.",
    "Load more": "더 보기",
    "Load more mixes": "믹스 더 보기",
    "Load more songs": "곡 더 보기",
    "Loading projects…": "프로젝트 불러오는 중…",
    "MIDI Input Channel": "MIDI 입력 채널",
    "Manage access": "접근 권한 관리",
    "Manual cloud saves": "수동 클라우드 저장",
    "Master Gain": "마스터 게인",
    "Master Pan": "마스터 팬",
    "Mismatched access account": "접근 권한의 계정이 일치하지 않습니다",
    "Mismatched project access": "프로젝트 접근 권한이 일치하지 않습니다",
    "Missing bundled source": "번들에 소스가 없습니다",
    "Missing verified cache acknowledgement": "확인된 기기 캐시 저장 정보가 없습니다",
    "Mix listing did not advance. Refresh and retry.":
        "믹스 목록을 더 불러오지 못했습니다. 새로고침 후 다시 시도하세요.",
    "Mix metadata is still catching up. Refresh or retry search.":
        "믹스 정보를 갱신 중입니다. 새로고침하거나 검색을 다시 시도하세요.",
    "Mixes could not be loaded. Retry.": "믹스를 불러오지 못했습니다. 다시 시도하세요.",
    "Monitoring is unavailable for the current audio route.":
        "현재 오디오 경로에서는 모니터링을 사용할 수 없습니다.",
    "More than one Frozen candidate needs recovery. Files are kept.":
        "복구할 Frozen 믹스가 여러 개 있습니다. 파일은 보존됩니다.",
    "My Cloud": "내 클라우드",
    "New invitation": "새 초대",
    "No account found. Check the username or verified email.":
        "계정을 찾을 수 없습니다. 사용자 이름 또는 인증된 이메일을 확인하세요.",
    "No collaborators yet.": "아직 공동 작업자가 없습니다.",
    "No effects": "효과 없음",
    "No effects on this row": "이 트랙에 효과가 없습니다",
    "No matching Frozen recovery intent is available. Files are kept.":
        "일치하는 Frozen 믹스 복구 정보가 없습니다. 파일은 보존됩니다.",
    "No pending requests.": "대기 중인 요청이 없습니다.",
    "No preserved device drafts are available.": "보관된 기기 초안이 없습니다.",
    "No private device draft is available.": "보관된 개인 기기 초안이 없습니다.",
    "No projects shared with you yet.": "아직 공유받은 프로젝트가 없습니다.",
    "No selected row": "선택된 행 없음",
    "Not on device": "기기에 없음",
    "On cloud": "클라우드에 있음",
    "On device · Cloud update available": "기기에 있음 · 클라우드 업데이트 있음",
    "On device · No newer cloud version": "기기에 있음 · 최신 클라우드 버전 없음",
    "On device · Up to date": "기기에 있음 · 최신 상태",
    "On this device": "이 기기에 있음",
    "Only a current Viewer can request Edit access. Refresh access or reopen the project.":
        "현재 보기 권한이 있는 사용자만 편집 권한을 요청할 수 있습니다. 권한을 새로 확인하거나 프로젝트를 다시 여세요.",
    "Only a saved personal Original can be prepared.": "저장된 개인 원본만 준비할 수 있습니다.",
    "Only invited people can open. Others with an enabled link can request access.":
        "초대받은 사용자만 열 수 있습니다. 그 외에는 활성화된 링크를 통해 접근 권한을 요청할 수 있습니다.",
    "Only the Owner can delete a shared mix.": "소유자만 공유 믹스를 삭제할 수 있습니다.",
    "Only the Owner can delete a shared song.": "소유자만 공유 곡을 삭제할 수 있습니다.",
    "Only the Owner can manage links.": "소유자만 링크를 관리할 수 있습니다.",
    "Only the Owner can prepare a local family.":
        "소유자만 기기의 프로젝트 모음을 준비할 수 있습니다.",
    "Only the owner can change access.": "소유자만 권한을 변경할 수 있습니다.",
    "Only the owner can publish this project.": "소유자만 이 프로젝트를 게시할 수 있습니다.",
    "Only the owner can review requests.": "소유자만 요청을 검토할 수 있습니다.",
    "Only the project owner can invite people.": "프로젝트 소유자만 사용자를 초대할 수 있습니다.",
    "Only the project owner can manage access.": "프로젝트 소유자만 권한을 관리할 수 있습니다.",
    "Only the project owner can remove a collaborator.":
        "프로젝트 소유자만 공동 작업자를 제거할 수 있습니다.",
    "Open and save the exact associated personal cloud Original before preparing it.":
        "준비하기 전에 연결된 개인 클라우드 원본을 열고 저장하세요.",
    "Open and save the family Original first.": "프로젝트 모음의 원본을 먼저 열고 저장하세요.",
    "Open before preparing": "준비 전에 열기",
    "Open cloud project {name}, {metadataSummary}":
        "클라우드 프로젝트 {name} 열기, {metadataSummary}",
    "Open demo project {name}": "데모 프로젝트 {name} 열기",
    "Open in Finder": "Finder에서 열기",
    "Open latest": "최신 버전 열기",
    "Open project": "프로젝트 열기",
    "Open project {name}, {accessibilitySubtitle}":
        "프로젝트 {name} 열기, {accessibilitySubtitle}",
    "Open recent project {name}": "최근 프로젝트 {name} 열기",
    "Open remaining mixes": "남은 믹스 열기",
    "Open the Original and resume Prepare for sharing to finish the saved family.":
        "저장된 프로젝트 모음을 완료하려면 원본을 열고 공유 준비를 계속하세요.",
    "Open the most recent preserved device draft as an independent copy? The shared cache and recovery files are kept.":
        "최근 보관된 기기 초안을 독립 복사본으로 열까요? 공유 복사본과 복구 파일은 유지됩니다.",
    "Open the verified cloud version before preparing this Original.":
        "이 원본을 준비하기 전에 검증된 클라우드 버전을 여세요.",
    "Open this cloud Original on this device first. Its verified working revision will be used for preparation.":
        "먼저 이 기기에서 클라우드 원본을 여세요. 확인된 작업 버전으로 공유를 준비합니다.",
    "Open to verify device access": "열어서 기기 권한 확인",
    "Other published mixes are available in this song.":
        "이 곡에 다른 게시된 믹스가 있습니다.",
    "Output": "출력",
    "Owned by {owner}": "소유자: {owner}",
    "Owner": "소유자",
    "Owner access cannot be removed.": "소유자의 권한은 제거할 수 없습니다.",
    "Pending…": "대기 중…",
    "People in this Project": "프로젝트 참여자",
    "Please sign in again to download this project.":
        "프로젝트를 다운로드하려면 다시 로그인하세요.",
    "Please sign in again to use project sharing.": "프로젝트 공유를 사용하려면 다시 로그인하세요.",
    "Prepare for sharing": "공유 준비",
    "Preparing Frozen mix…": "Frozen 믹스 준비 중…",
    "Preparing a verified snapshot…": "검증된 스냅샷 준비 중…",
    "Preparing cloud save…": "클라우드 저장 준비 중…",
    "Previous removal confirmed. Current access may have changed.":
        "이전 권한 제거가 확인되었습니다. 현재 권한은 변경되었을 수 있습니다.",
    "Project Access": "프로젝트 접근 권한",
    "Project BPM detected and set to": "감지된 프로젝트 BPM으로 설정:",
    "Project access changed. Retry this save to confirm its outcome.":
        "프로젝트 권한이 변경되었습니다. 이 저장을 재시도하여 결과를 확인하세요.",
    "Project access changed. Your device copy is kept.":
        "프로젝트 권한이 변경되었습니다. 기기 복사본은 보존됩니다.",
    "Project access is unavailable. Please retry.":
        "프로젝트에 접근할 수 없습니다. 다시 시도하세요.",
    "Project actions": "프로젝트 작업",
    "Project assets changed while preparing. Retry.":
        "준비 중 프로젝트 파일이 변경되었습니다. 다시 시도하세요.",
    "Project invitation links are temporarily disabled.":
        "프로젝트 초대 링크가 일시적으로 비활성화되었습니다.",
    "Project link access is unavailable.": "프로젝트 링크로 접근할 수 없습니다.",
    "Project link configuration changed. Please contact support.":
        "프로젝트 링크 설정이 변경되었습니다. 고객 지원에 문의하세요.",
    "Project links are disabled.": "프로젝트 링크가 비활성화되었습니다.",
    "Project links are not configured.": "프로젝트 링크가 설정되지 않았습니다.",
    "Project opening was cancelled.": "프로젝트 열기가 취소되었습니다.",
    "Project opening was cancelled. Your draft is kept.":
        "프로젝트 열기가 취소되었습니다. 초안은 보존됩니다.",
    "Project options": "프로젝트 옵션",
    "Project session changed.": "프로젝트 세션이 변경되었습니다.",
    "Project sharing is not configured.": "프로젝트 공유가 설정되지 않았습니다.",
    "Project sharing is temporarily disabled.": "프로젝트 공유가 일시적으로 비활성화되었습니다.",
    "Project sharing is temporarily unavailable.": "프로젝트 공유를 일시적으로 사용할 수 없습니다.",
    "Project sharing is unavailable. Please retry.":
        "프로젝트 공유를 사용할 수 없습니다. 다시 시도하세요.",
    "Project sharing is unavailable. Retry to confirm its outcome.":
        "프로젝트 공유를 사용할 수 없습니다. 다시 시도하여 결과를 확인하세요.",
    "Project sharing returned invalid data. Please retry.":
        "프로젝트 공유 응답이 올바르지 않습니다. 다시 시도하세요.",
    "Project sharing was cancelled.": "프로젝트 공유가 취소되었습니다.",
    "Projects you open on this device appear here.":
        "이 기기에서 연 프로젝트가 여기에 표시됩니다.",
    "Publish this Original and its saved Frozen mixes before inviting people. Preparing does not grant access.":
        "초대하기 전에 이 원본과 저장된 Frozen 믹스를 게시하세요. 준비만으로는 권한이 부여되지 않습니다.",
    "Published members are kept. A Frozen mix still needs publication or local acknowledgement; retry preparation.":
        "게시된 믹스는 유지됩니다. Frozen 믹스의 게시 또는 기기 반영이 필요합니다. 준비를 다시 시도하세요.",
    "Published project": "게시된 프로젝트",
    "Published to cloud.": "클라우드에 게시되었습니다.",
    "Published. Newer local changes remain on this device.":
        "게시되었습니다. 이후 기기 변경 사항은 이 기기에 남아 있습니다.",
    "Published. Reopen the project to refresh this editor’s cloud status.":
        "게시되었습니다. 프로젝트를 다시 열어 클라우드 상태를 갱신하세요.",
    "Published; Retry to recover local sync metadata":
        "게시됨 · 기기 동기화 정보를 복구하려면 재시도",
    "Published; local member recovery needs Retry. Your candidate and receipt are kept.":
        "게시되었습니다. 기기 믹스 복구를 다시 시도하세요. 믹스와 게시 확인 정보는 보존됩니다.",
    "Published; local sync metadata needs recovery": "게시됨 · 기기 동기화 정보 복구 필요",
    "Published; local sync metadata needs recovery.":
        "게시되었습니다. 기기 동기화 정보 복구가 필요합니다.",
    "Published; local sync metadata needs recovery. Retry Prepare for sharing.":
        "게시되었습니다. 기기 동기화 정보 복구가 필요합니다. 공유 준비를 다시 시도하세요.",
    "Published; local sync metadata needs recovery. Retry to confirm.":
        "게시되었습니다. 기기 동기화 정보 복구가 필요합니다. 다시 시도하여 확인하세요.",
    "Published; local sync metadata needs recovery. Retry to record the confirmed result.":
        "게시되었습니다. 기기의 동기화 정보 복구가 필요합니다. 재시도하여 확인된 결과를 반영하세요.",
    "Publishing cloud revision…": "클라우드 버전 게시 중…",
    "Publishing mix {current} of {total}: {status}":
        "믹스 {current}/{total} 게시 중: {status}",
    "Publishing mix {current} of {total}…": "믹스 {current}/{total} 게시 중…",
    "Recent": "최근 항목",
    "Recent history is unavailable. Your projects are available in Browse.":
        "최근 기록을 사용할 수 없습니다. 둘러보기에서 프로젝트를 찾을 수 있습니다.",
    "Recipient caches cannot create cloud Originals.":
        "공유받은 기기 복사본에서는 클라우드 원본을 만들 수 없습니다.",
    "Record target": "녹음 대상",
    "Recording the published revision…": "게시된 버전 반영 중…",
    "Recover cloud save": "클라우드 저장 복구",
    "Recover device draft": "기기 초안 복구",
    "Recover device drafts": "기기 초안 복구",
    "Recover instead of cache": "기기 복사본 대신 복구",
    "Recover the first publication with the account that started it. Legacy upload is unavailable for this pending save.":
        "첫 게시를 시작한 계정으로 복구하세요. 대기 중인 이 저장에는 이전 업로드 방식을 사용할 수 없습니다.",
    "Recovering Frozen mix…": "Frozen 믹스 복구 중…",
    "Recovery was cancelled.": "복구가 취소되었습니다.",
    "Refresh Cloud to open the latest version. Your device work is kept.":
        "최신 버전을 열려면 클라우드를 새로고침하세요. 기기 작업은 보존됩니다.",
    "Refresh access": "권한 새로 확인",
    "Refresh link settings": "링크 설정 새로고침",
    "Refresh people": "참여자 새로고침",
    "Refresh request status": "요청 상태 새로고침",
    "Removal confirmed.": "권한 제거가 확인되었습니다.",
    "Remove access": "권한 제거",
    "Remove from view": "목록에서 삭제",
    "Remove another device project before recovering this draft.":
        "이 초안을 복구하려면 다른 기기 프로젝트를 먼저 제거하세요.",
    "Remove from Device": "기기에서 제거",
    "Remove {value1} access for {label}?": "{label}님의 {value1} 권한을 제거할까요?",
    "Replace": "교체",
    "Replace this link? The previous link will stop working. Direct invitations remain.":
        "링크를 재설정할까요? 이전 링크는 더 이상 작동하지 않습니다. 직접 초대는 유지됩니다.",
    "Request Edit Access": "편집 권한 요청",
    "Request access": "접근 권한 요청",
    "Request again": "다시 요청",
    "Request review cancelled.": "요청 검토가 취소되었습니다.",
    "Requests Edit access": "편집 권한 요청",
    "Requests access": "접근 권한 요청",
    "Reserving cloud storage…": "클라우드 저장 공간 확보 중…",
    "Reset link": "링크 재설정",
    "Resize or collapse right panel": "오른쪽 패널 크기 조절 또는 접기",
    "Resolve cloud conflict": "클라우드 충돌 해결",
    "Response too large": "응답이 너무 큽니다",
    "Restricted": "제한됨",
    "Retry Frozen mix recovery": "Frozen 믹스 복구 재시도",
    "Retry access change for {value1}": "{value1}님의 권한 변경 재시도",
    "Retry cloud families": "클라우드 프로젝트 모음 재시도",
    "Retry draft recovery": "초안 복구 재시도",
    "Retry in {seconds}s.": "{seconds}초 후 다시 시도하세요.",
    "Retry invitation": "초대 재시도",
    "Retry link action": "링크 작업 재시도",
    "Retry people list": "참여자 목록 재시도",
    "Retry removal for {value1}": "{value1}님의 권한 제거 재시도",
    "Retry request": "요청 재시도",
    "Retry request list": "요청 목록 재시도",
    "Retry search": "검색 재시도",
    "Retry to confirm this cloud save. Your local work is kept.":
        "클라우드 저장을 확인하려면 다시 시도하세요. 기기 작업은 보존됩니다.",
    "Retry {decision} for {value1}": "{value1}님의 요청 {decision} 재시도",
    "Review Requests": "요청 검토",
    "Sample Buffer Size": "샘플 버퍼 크기",
    "Sample Rate": "샘플 레이트",
    "Save a copy": "복사본 저장",
    "Save an independent copy to keep editing.": "계속 편집하려면 독립 복사본을 저장하세요.",
    "Save an independent rendered copy to edit": "편집하려면 독립 렌더링 복사본 저장",
    "Save an independent rendered copy to edit this project.":
        "이 프로젝트를 편집하려면 독립 렌더링 복사본을 저장하세요.",
    "Save project export": "프로젝트 내보내기 저장",
    "Save to cloud": "클라우드에 저장",
    "Saved on this device": "이 기기에 저장됨",
    "Saving to cloud…": "클라우드에 저장 중…",
    "Scroll timeline left": "타임라인 왼쪽으로 스크롤",
    "Scroll timeline right": "타임라인 오른쪽으로 스크롤",
    "Search instruments": "악기 검색",
    "Searching mixes…": "믹스 검색 중…",
    "Select an effect": "효과 선택",
    "Selected input device is not available.": "선택한 입력 장치를 사용할 수 없습니다.",
    "Send invitation": "초대 보내기",
    "Share project": "프로젝트 공유",
    "Share your project, collab with others.": "프로젝트를 공유하고 함께 작업하세요.",
    "Share | Export": "공유 | 내보내기",
    "Shared device recovery needs attention. Its files are kept.":
        "공유 기기 복사본의 복구가 필요합니다. 파일은 보존됩니다.",
    "Shared editing is not available in this build. Your local work is kept.":
        "이 버전에서는 공유 편집을 사용할 수 없습니다. 기기 작업은 보존됩니다.",
    "Shared project": "공유 프로젝트",
    "Shared with Me": "공유받은 프로젝트",
    "Sharing was cancelled.": "공유가 취소되었습니다.",
    "Show demo project thumbnails": "데모 프로젝트 미리보기 표시",
    "Show demo projects as a list": "데모 프로젝트 목록 표시",
    "Show in File Explorer": "파일 탐색기에 표시",
    "Show in Files": "파일 앱에 표시",
    "Show mixes": "믹스 표시",
    "Sign in again to continue this save.": "이 저장을 계속하려면 다시 로그인하세요.",
    "Sign in to see projects shared with you.": "공유받은 프로젝트를 보려면 로그인하세요.",
    "Sign in to the account that owns this project to download it.":
        "다운로드하려면 이 프로젝트를 소유한 계정으로 로그인하세요.",
    "Sign in to the account that started sharing this local project to recover its save. Your work is kept.":
        "저장을 복구하려면 이 기기 프로젝트의 공유를 시작한 계정으로 로그인하세요. 작업은 보존됩니다.",
    "Sign in to the account that started this cloud save to finish it. Your work is kept.":
        "클라우드 저장을 완료하려면 저장을 시작한 계정으로 로그인하세요. 작업은 보존됩니다.",
    "Sign in to the account that started this cloud save to recover it. Your local work is kept.":
        "저장을 복구하려면 이 클라우드 저장을 시작한 계정으로 로그인하세요. 기기 작업은 보존됩니다.",
    "Snap to grid": "그리드에 맞추기",
    "Some mixes could not be searched.": "일부 믹스를 검색하지 못했습니다.",
    "Some mixes could not be searched. Loaded results are kept.":
        "일부 믹스를 검색하지 못했습니다. 불러온 결과는 유지됩니다.",
    "Source Version History is available only to the Owner.":
        "원본 버전 기록은 소유자만 사용할 수 있습니다.",
    "Stop playback or recording and finish compatible-version preparation before saving to cloud.":
        "클라우드에 저장하기 전에 재생 또는 녹음을 중지하고 호환 버전 준비를 완료하세요.",
    "Stop playback or recording before preparing the save.":
        "저장을 준비하기 전에 재생 또는 녹음을 중지하세요.",
    "Stop playback or recording first": "재생 또는 녹음을 먼저 중지하세요",
    "Stop playback or recording, and finish compatibility preparation before uploading.":
        "업로드 전에 재생 또는 녹음을 중지하고 호환 버전 준비를 완료하세요.",
    "Stop recording before changing audio device settings":
        "오디오 장치 설정을 변경하기 전에 녹음을 중지하세요",
    "Switch account": "계정 전환",
    "System Default": "시스템 기본값",
    "System default": "시스템 기본값",
    "System default input": "시스템 기본 입력",
    "Tempo and time settings": "템포 및 시간 설정",
    "The Frozen mix needs recovery. Your source and candidate are kept.":
        "Frozen 믹스 복구가 필요합니다. 원본과 준비된 믹스는 보존됩니다.",
    "The Original publication could not be confirmed. Retry this preparation.":
        "원본 게시를 확인하지 못했습니다. 준비를 다시 시도하세요.",
    "The Owner declined your access request.": "소유자가 접근 권한 요청을 거절했습니다.",
    "The Owner declined your request. Current View access depends on sharing settings.":
        "소유자가 요청을 거절했습니다. 현재 보기 권한은 공유 설정에 따라 달라집니다.",
    "The Owner family binding changed. Your mix is kept.":
        "소유자의 프로젝트 모음 연결이 변경되었습니다. 믹스는 보존됩니다.",
    "The bundle was not uploaded. Retry this save.":
        "프로젝트 번들이 업로드되지 않았습니다. 저장을 다시 시도하세요.",
    "The cache changed. Confirm recovery again.":
        "기기 복사본이 변경되었습니다. 복구를 다시 확인하세요.",
    "The cloud download manifest was invalid. Please retry.":
        "클라우드 다운로드 정보가 올바르지 않습니다. 다시 시도하세요.",
    "The cloud project changed. Your local work is kept. Open latest, save a copy, or cancel.":
        "클라우드 프로젝트가 변경되었습니다. 기기 작업은 보존됩니다. 최신 버전 열기, 복사본 저장 또는 취소를 선택하세요.",
    "The cloud project download was incomplete or corrupted. Please retry.":
        "클라우드 프로젝트 다운로드가 불완전하거나 손상되었습니다. 다시 시도하세요.",
    "The cloud save is still recovering. Your local work is kept; retry opening shortly.":
        "클라우드 저장을 복구 중입니다. 기기 작업은 보존됩니다. 잠시 후 다시 여세요.",
    "The cloud upload returned invalid data. Your local work is kept.":
        "클라우드 업로드 응답이 올바르지 않습니다. 기기 작업은 보존됩니다.",
    "The copy could not be opened. Your source work is kept.":
        "복사본을 열지 못했습니다. 원본 작업은 보존됩니다.",
    "The device cache changed. Confirm removal again.":
        "기기 복사본이 변경되었습니다. 제거를 다시 확인하세요.",
    "The device copy could not be saved. Your source is kept.":
        "기기 복사본을 저장하지 못했습니다. 원본은 보존됩니다.",
    "The device copy was saved. Cloud opening needs Retry; both projects are kept.":
        "기기 복사본을 저장했습니다. 클라우드 열기를 다시 시도하세요. 두 프로젝트 모두 보존됩니다.",
    "The device draft changed. Its files are kept.":
        "기기 초안이 변경되었습니다. 파일은 보존됩니다.",
    "The device draft could not be recovered. Its files are kept.":
        "기기 초안을 복구하지 못했습니다. 파일은 보존됩니다.",
    "The download expired. Please retry.": "다운로드가 만료되었습니다. 다시 시도하세요.",
    "The draft association changed. Its files are kept.":
        "초안의 연결 정보가 변경되었습니다. 파일은 보존됩니다.",
    "The draft changed while preserving work. Retry.":
        "작업을 보존하는 동안 초안이 변경되었습니다. 다시 시도하세요.",
    "The draft exceeds safe recovery limits. Its files are kept.":
        "초안이 안전한 복구 한도를 초과합니다. 파일은 보존됩니다.",
    "The draft state does not match this cache.": "초안 상태가 이 기기 복사본과 일치하지 않습니다.",
    "The draft was recovered. Device cache cleanup will retry on reopening.":
        "초안이 복구되었습니다. 다시 열 때 기기 복사본 정리를 재시도합니다.",
    "The editor is not ready to save.": "편집기가 아직 저장할 준비가 되지 않았습니다.",
    "The family binding changed. Saved work is kept.":
        "프로젝트 모음의 연결 정보가 변경되었습니다. 저장된 작업은 보존됩니다.",
    "The first-publication intent needs recovery. Local files are kept.":
        "첫 게시 정보의 복구가 필요합니다. 기기 파일은 보존됩니다.",
    "The independent copy was created. Finish draft recovery before leaving this window.":
        "독립 복사본을 만들었습니다. 이 창을 떠나기 전에 초안 복구를 완료하세요.",
    "The invitation changed. Start a new invitation.":
        "초대 정보가 변경되었습니다. 새 초대를 시작하세요.",
    "The link is disabled. Enable it before copying.":
        "링크가 비활성화되어 있습니다. 복사하려면 먼저 활성화하세요.",
    "The new mix needs verified local recovery.": "새 믹스의 검증된 기기 복구가 필요합니다.",
    "The open project changed. Reopen it before sharing.":
        "열린 프로젝트가 변경되었습니다. 공유하기 전에 다시 여세요.",
    "The project bundle is too large.": "프로젝트 번들이 너무 큽니다.",
    "The project contains too many or oversized assets.":
        "프로젝트에 파일이 너무 많거나 파일 크기가 너무 큽니다.",
    "The project has too many or oversized assets.":
        "프로젝트에 파일이 너무 많거나 파일 크기가 너무 큽니다.",
    "The project list expired. Refresh to load it again.":
        "프로젝트 목록이 만료되었습니다. 새로고침하여 다시 불러오세요.",
    "The project owner’s cloud capacity or accounting prevents this save. Your device draft is kept.":
        "프로젝트 소유자의 클라우드 용량 또는 집계 상태로 인해 저장할 수 없습니다. 기기 초안은 보존됩니다.",
    "The published snapshot can be shared. Local changes are uploaded only when you choose to save.":
        "게시된 스냅샷을 공유할 수 있습니다. 기기 변경 사항은 저장을 선택할 때만 업로드됩니다.",
    "The recorded publication needs authoritative recovery. Your receipt, bundle and local work are kept. Retry to check the same operation.": "게시 결과를 서버에서 확인하여 복구해야 합니다. 게시 확인 정보, 번들 및 기기 작업은 보존됩니다. 같은 작업을 다시 확인하세요.",
    "The removal could not be confirmed. Refresh the people list.":
        "권한 제거를 확인하지 못했습니다. 참여자 목록을 새로고침하세요.",
    "The request timed out. Retry to confirm its outcome.":
        "요청 시간이 초과되었습니다. 재시도하여 결과를 확인하세요.",
    "The retained Frozen candidate needs recovery. Files are kept.":
        "보관된 Frozen 믹스의 복구가 필요합니다. 파일은 보존됩니다.",
    "The retained Frozen mix needs recovery. Files are kept; no new mix will be created.":
        "보관된 Frozen 믹스 복구가 필요합니다. 파일은 보존되며 새 믹스는 만들지 않습니다.",
    "The retained family preparation needs recovery. Files are kept.":
        "보관된 프로젝트 모음의 공유 준비 복구가 필요합니다. 파일은 보존됩니다.",
    "The retained family preparation needs recovery. Its files are kept.":
        "보관된 프로젝트 모음의 공유 준비 복구가 필요합니다. 파일은 보존됩니다.",
    "The saved publication intent is unavailable. Local files are kept.":
        "저장된 게시 정보를 사용할 수 없습니다. 기기 파일은 보존됩니다.",
    "The saved upload bundle is unavailable or changed. Local work is kept.":
        "저장된 업로드 번들이 없거나 변경되었습니다. 기기 작업은 보존됩니다.",
    "The saved upload intent needs recovery. Local files are kept.":
        "저장된 업로드 정보의 복구가 필요합니다. 기기 파일은 보존됩니다.",
    "The upload destination or bundle is not valid. Your work is kept.":
        "업로드 대상 또는 번들이 올바르지 않습니다. 작업은 보존됩니다.",
    "The upload intent does not match this local project. Files are retained.":
        "업로드 정보가 이 기기 프로젝트와 일치하지 않습니다. 파일은 보존됩니다.",
    "This Original is not available for sharing under this account.":
        "이 계정에서는 이 원본을 공유할 수 없습니다.",
    "This access action is unavailable on this server. Try again after the sharing service is updated.":
        "이 서버에서는 이 권한 작업을 사용할 수 없습니다. 공유 서비스 업데이트 후 다시 시도하세요.",
    "This account already has a different access role. Change it in People in this Project.":
        "이 계정에는 이미 다른 권한이 있습니다. 프로젝트 참여자에서 변경하세요.",
    "This account already has {value1} access.": "이 계정에는 이미 {value1} 권한이 있습니다.",
    "This account cannot access the project. Sign in to the invited account or retry.":
        "이 계정은 프로젝트에 접근할 수 없습니다. 초대받은 계정으로 로그인하거나 다시 시도하세요.",
    "This account cannot download this project.": "이 계정은 이 프로젝트를 다운로드할 수 없습니다.",
    "This account cannot receive Edit access.": "이 계정에는 편집 권한을 부여할 수 없습니다.",
    "This action is unavailable on this server. An update may be required.":
        "이 서버에서는 이 작업을 사용할 수 없습니다. 업데이트가 필요할 수 있습니다.",
    "This cloud identity is already in use. Your local work is kept; open the existing cloud version or save an independent copy.":
        "이 클라우드 식별자가 이미 사용 중입니다. 기기 작업은 보존됩니다. 기존 클라우드 버전을 열거나 독립 복사본을 저장하세요.",
    "This cloud project is no longer available.":
        "이 클라우드 프로젝트는 더 이상 사용할 수 없습니다.",
    "This device copy changed. It was kept in View Only; save an independent copy before replacing it.":
        "기기 복사본이 변경되었습니다. 보기 전용으로 보존되었습니다. 교체하기 전에 독립 복사본을 저장하세요.",
    "This device could not create another row right now.":
        "현재 이 기기에서 행을 추가하지 못했습니다.",
    "This download path supports personal cloud Originals only.":
        "이 다운로드 경로는 개인 클라우드 원본만 지원합니다.",
    "This draft belongs to another cloud project.":
        "이 초안은 다른 클라우드 프로젝트에 속해 있습니다.",
    "This family exceeds the supported preparation inventory.":
        "이 프로젝트 모음은 지원되는 준비 목록의 한도를 초과합니다.",
    "This mix was deleted": "이 믹스는 삭제되었습니다",
    "This person’s access changed. Refresh and confirm again.":
        "이 사용자의 권한이 변경되었습니다. 새로고침 후 다시 확인하세요.",
    "This project exceeds the app’s safe bundle import limit (512 MiB).":
        "프로젝트가 앱의 안전한 번들 가져오기 한도(512 MiB)를 초과합니다.",
    "This project is already opening. Please retry.":
        "이 프로젝트를 이미 여는 중입니다. 다시 시도하세요.",
    "This project is not available in the current cloud listing. Retry shortly; its Recent reference is kept.":
        "현재 클라우드 목록에서 프로젝트를 찾을 수 없습니다. 잠시 후 다시 시도하세요. 최근 항목은 유지됩니다.",
    "This project is not ready for sharing in this build.":
        "이 버전에서는 이 프로젝트를 공유할 준비가 되지 않았습니다.",
    "This project link is disabled.": "이 프로젝트 링크는 비활성화되어 있습니다.",
    "This project link is no longer available.": "이 프로젝트 링크는 더 이상 사용할 수 없습니다.",
    "This project needs a verified cloud publication before downloading.":
        "다운로드하려면 검증된 클라우드 게시가 필요합니다.",
    "This project needs a verified cloud publication before sharing.":
        "공유하려면 검증된 클라우드 게시가 필요합니다.",
    "This recovery belongs to another account.": "이 복구 정보는 다른 계정의 것입니다.",
    "This removes direct access. Anyone with an enabled View link may still view. Previously downloaded content may remain available.": "직접 접근 권한이 제거됩니다. 활성화된 보기 링크가 있으면 계속 볼 수 있습니다. 이전에 다운로드한 콘텐츠는 계속 사용할 수 있습니다.",
    "This request changed. Refresh and confirm again.":
        "이 요청이 변경되었습니다. 새로고침 후 다시 확인하세요.",
    "This save could not be confirmed. Retry to check its outcome. Your local work is kept.":
        "저장을 확인하지 못했습니다. 재시도하여 결과를 확인하세요. 기기 작업은 보존됩니다.",
    "This save exceeds your cloud storage limit.":
        "이 저장은 클라우드 저장 공간 한도를 초과합니다.",
    "This shared copy needs access verification. Its files have been kept.":
        "이 공유 복사본의 권한을 확인해야 합니다. 파일은 보존되었습니다.",
    "This shared project is no longer available.":
        "이 공유 프로젝트는 더 이상 사용할 수 없습니다.",
    "This upload intent does not match its saved bundle. Your work is kept.":
        "업로드 정보가 저장된 번들과 일치하지 않습니다. 작업은 보존됩니다.",
    "Timeline scrollbar": "타임라인 스크롤바",
    "Timeline tool": "타임라인 도구",
    "Too many sharing requests. Please wait before retrying.":
        "공유 요청이 너무 많습니다. 잠시 후 다시 시도하세요.",
    "Unavailable": "사용 불가",
    "Unavailable account": "사용할 수 없는 계정",
    "Unsaved device changes": "저장되지 않은 기기 변경 사항",
    "Unsupported linked asset": "지원하지 않는 연결된 에셋입니다",
    "Up to date in cloud": "클라우드 최신 상태",
    "Upload latest changes": "최신 변경 사항 업로드",
    "Uploading verified snapshot…": "검증된 스냅샷 업로드 중…",
    "Usage limits are not available in this local debug session. Production usage data is served through the LLM proxy.":
        "이 로컬 디버그 세션에서는 사용량 한도를 확인할 수 없습니다. 운영 환경의 사용량 데이터는 LLM 프록시를 통해 제공됩니다.",
    "Use the recipient’s unique username.": "받는 사람의 고유 사용자 이름을 사용하세요.",
    "View": "보기",
    "View Only": "보기 전용",
    "View Only · Save a copy to keep editing": "보기 전용 · 계속 편집하려면 복사본 저장",
    "View access": "보기 권한",
    "View access granted": "보기 권한이 부여되었습니다",
    "Viewer downloads are disabled.": "보기 권한 사용자의 다운로드가 비활성화되어 있습니다.",
    "You can play this mix. Use Save a copy to edit a rendered copy on this device.":
        "이 믹스를 재생할 수 있습니다. 이 기기에서 렌더링된 복사본을 편집하려면 복사본 저장을 사용하세요.",
    "You can undo everything after it runs.": "실행 후 모든 변경 사항을 실행 취소할 수 있습니다.",
    "Your device draft and its original cloud base were kept.":
        "기기 초안과 원래 클라우드 기준 버전이 보존되었습니다.",
    "Your device draft is kept. Open the latest cloud version or save an independent copy.":
        "기기 초안은 보존됩니다. 최신 클라우드 버전을 열거나 독립 복사본을 저장하세요.",
    "Your device project limit is full. Replace this device cache with the recovered independent draft using the same slot? Cloud access is unchanged, and recovery files are kept.": "기기 프로젝트 수 한도에 도달했습니다. 같은 공간을 사용하여 기기 복사본을 복구된 독립 초안으로 교체할까요? 클라우드 권한은 변경되지 않으며 복구 파일은 보존됩니다.",
    "Your local project changed while preparing. Retry.":
        "준비 중 기기 프로젝트가 변경되었습니다. 다시 시도하세요.",
    "Your local project limit has been reached.": "기기 프로젝트 수 한도에 도달했습니다.",
    "Your local work is kept. Open the latest version to compare, or save an independent copy.":
        "기기 작업은 보존됩니다. 최신 버전을 열어 비교하거나 독립 복사본을 저장하세요.",
    "Your previous request is closed. Current access is checked before a new request.":
        "이전 요청은 종료되었습니다. 새 요청 전에 현재 권한을 확인합니다.",
    "Your session changed. Your draft is kept in device recovery.":
        "세션이 변경되었습니다. 초안은 기기 복구에 보존됩니다.",
    "approve": "승인",
    "decline": "거절",
    "mix": "믹스",
    "mixes": "믹스",
    "project owner": "프로젝트 소유자",
    "samples": "샘플",
    "{_progress}\nAny completed mixes are kept. Retry continues the unfinished preparation.":
        "{_progress}\n게시된 믹스는 유지됩니다. 다시 시도하면 완료되지 않은 준비를 계속합니다.",
    "{count} Projects": "프로젝트 {count}개",
    "{publishedMemberCount} {value1}{value2}{value3}":
        "{value1} {publishedMemberCount}개{value2}{value3}",
    "{value1} access granted.": "{value1} 권한이 부여되었습니다.",
  },
  "ja": {
    "This device copy is unavailable. Refresh your library and try again.": "このデバイスのプロジェクトを利用できません。ライブラリを更新して、もう一度お試しください。",
    "Original opened with unavailable plugins disabled. Rendered audio is available for the full sound.": "利用できないプラグインを無効にしてオリジナルを開きました。完全なサウンドを聴けるレンダリング済みのオーディオがあります。",
    "Plugin audio": "プラグインのオーディオ",
    "This row was stemmed to audio because this device does not have: {plugins}.": "この端末に次のプラグインがないため、この行はオーディオにレンダリングされています：{plugins}。",
    // Project plugin recovery and optional prepared playback.
    "Some plugins are unavailable. Their instruments are silent and effects are skipped. Your notes and settings are kept. See Project Settings for details.": "一部のプラグインを利用できません。該当する音源は無音になり、エフェクトは適用されません。ノートと設定は保持されます。詳細はプロジェクト設定で確認してください。",
    "Details": "詳細",
    "Open Original": "オリジナルを開く",
    "Listen to rendered audio": "レンダリング済みのオーディオを聴く",
    "Edit the Original with unavailable plugins disabled.": "利用できないプラグインを無効にしてオリジナルを編集します。",
    "Play the rendered audio. Editing requires a separate copy.": "レンダリング済みのオーディオを再生します。編集には別のコピーが必要です。",
    "Comments could not be saved. Try again.": "コメントを保存できませんでした。もう一度お試しください。",
    "Rendered audio is out of date. Prepare it again on a device with the plugins.": "レンダリング済みのオーディオが古くなっています。プラグインがある端末で準備し直してください。",
    "Could not open this audio view. Try again.": "このオーディオ表示を開けませんでした。もう一度お試しください。",
    "Prepare audio on a device with all of this project’s plugins.": "このプロジェクトのすべてのプラグインがある端末でオーディオを準備してください。",
    "Some instruments remain unavailable. Saved settings are kept.": "一部の音源を引き続き利用できません。保存済みの設定は保持されます。",
    "Desktop plugins restored from the saved project snapshots.": "保存済みのプロジェクトスナップショットからデスクトッププラグインを復元しました。",
    "Plugin restore retried. Remaining issues: {count}.": "プラグインの復元を再試行しました。残りの問題：{count}件。",
    "This instrument is unavailable on this device. Its MIDI notes and plugin settings are kept; it will stay silent until you choose an available instrument.": "この端末ではこの音源を利用できません。MIDIノートとプラグイン設定は保持され、利用可能な音源を選ぶまで無音になります。",
    "Waiting to restore this instrument from the saved project.": "保存済みのプロジェクトからこの音源を復元するのを待っています。",
    "Instrument unavailable": "音源を利用できません",
    "{name} is silent on this device. MIDI notes and plugin settings are kept.": "この端末では{name}は無音になります。MIDIノートとプラグイン設定は保持されます。",
    "This plugin is unavailable on this device. Its settings are kept; audio passes through without it.": "この端末ではこのプラグインを利用できません。設定は保持され、オーディオはこのエフェクトを適用せずに通過します。",
    "Project Recovery": "プロジェクトの復旧",
    "No recovery or missing-asset notices for this session.": "このセッションには復旧や不足しているファイルに関する通知はありません。",
    "Retry Desktop Plugin Restore": "デスクトッププラグインの復元を再試行",
    "Instrument: {name}": "音源：{name}",
    "Row {row} FX: {name}": "{row}行目のエフェクト：{name}",
    "Master FX: {name}": "マスターエフェクト：{name}",
    "Row {row} FX Missing Plugin": "{row}行目のエフェクトプラグインがありません",
    "Row {row} FX Restored Approximately": "{row}行目のエフェクトを部分的に復元しました",
    "Master FX Missing Plugin": "マスターエフェクトプラグインがありません",
    "Master FX Restored Approximately": "マスターエフェクトを部分的に復元しました",
    "Instrument Plugin Missing": "音源プラグインがありません",
    "Waiting to restore this plugin from the saved project.": "保存済みのプロジェクトからこのプラグインを復元するのを待っています。",
    "Restoring plugin from saved project state.": "保存済みのプロジェクト状態からプラグインを復元しています。",
    "Retrying restore from saved project state.": "保存済みのプロジェクト状態からの復元を再試行しています。",
    "Retrying instrument restore from saved project state.": "保存済みのプロジェクト状態から音源の復元を再試行しています。",
    "Restoring instrument from saved project state.": "保存済みのプロジェクト状態から音源を復元しています。",
    "Restored successfully.": "復元しました。",
    "The instrument plugin could not be instantiated on this Mac.": "このMacで音源プラグインを起動できませんでした。",
    "The plugin could not be instantiated on this Mac.": "このMacでプラグインを起動できませんでした。",
    "Plugin is quarantined after a previous crash during load. Use Retry to attempt loading it again.": "以前の読み込み時にクラッシュしたため、このプラグインは隔離されています。再試行するともう一度読み込めます。",
    "The plugin loaded, but Mixroom could only restore exposed parameters instead of the full saved plugin chunk.": "プラグインは読み込まれましたが、保存済みの全状態ではなく、公開パラメータのみ復元できました。",
    "The MIDI clip and saved plugin state were kept, but the live instrument could not be restored.": "MIDIクリップと保存済みのプラグイン状態は保持されましたが、音源を復元できませんでした。",
    "Project opened: {notice}. See Project Settings for details.": "プロジェクトを開きました：{notice}。詳細はプロジェクト設定で確認してください。",
    "Project opened with {count} loading notices. See Project Settings for details.": "プロジェクトを開きました。読み込みに関する通知が{count}件あります。詳細はプロジェクト設定で確認してください。",
    "This project belongs to another account, so it cannot be saved to this account’s cloud.": "このプロジェクトは別のアカウントのものなので、現在のアカウントのクラウドには保存できません。",
    "Saved on this device. This project belongs to another account, so it cannot be saved to this account’s cloud.": "このデバイスに保存しました。このプロジェクトは別のアカウントのものなので、現在のアカウントのクラウドには保存できません。",
    "Project belongs to another account": "別のアカウントのプロジェクト",
    "You cannot save or share this project to the current account’s cloud. Sign in to the original account, or save a copy on this device to share from this account. The copy will not include the other account’s comments.": "このプロジェクトを現在のアカウントのクラウドに保存または共有することはできません。元のアカウントにサインインするか、このデバイスにコピーを保存して現在のアカウントから共有してください。コピーに別のアカウントのコメントは含まれません。",
    "Another account started this cloud save, so you cannot finish or share it with this account. Sign in to that account, or save a copy on this device to share from this account. The copy will not include the other account’s comments.": "このクラウド保存は別のアカウントで開始されたため、現在のアカウントでは完了や共有ができません。そのアカウントにサインインするか、このデバイスにコピーを保存して現在のアカウントから共有してください。コピーに別のアカウントのコメントは含まれません。",
    "Comments are unavailable because another account started this cloud save.": "別のアカウントでこのクラウド保存を開始したため、コメントを利用できません。",
    "Comments are unavailable because this project belongs to another account.": "このプロジェクトは別のアカウントのものなので、コメントを利用できません。",
    "Learn more": "詳細を見る",
    "Cloud save started by another account": "別のアカウントで開始されたクラウド保存",
    "A cloud save for this project was started under another account. Sign in to that account to finish it, or save a separate copy on this device. Comments from the other account will not be included.": "このプロジェクトのクラウド保存は別のアカウントで開始されました。完了するにはそのアカウントにサインインするか、このデバイスに別のコピーを保存してください。別のアカウントのコメントは含まれません。",
    "This cloud save was started under another account, so it cannot be completed or shared with this account. Sign in to the original account or save a separate copy on this device. Comments from the other account will not be included.": "このクラウド保存は別のアカウントで開始されたため、現在のアカウントでは完了や共有ができません。元のアカウントにサインインするか、このデバイスに別のコピーを保存してください。別のアカウントのコメントは含まれません。",
    "A cloud save for this project was started under another account and cannot be completed with this account.": "このプロジェクトのクラウド保存は別のアカウントで開始されたため、現在のアカウントでは完了できません。",
    "Saved on this device. A cloud save for this project was started under another account and cannot be completed with this account.": "このデバイスに保存しました。このプロジェクトのクラウド保存は別のアカウントで開始されたため、現在のアカウントでは完了できません。",
    "Project linked to another account": "別のアカウントに関連付けられたプロジェクト",
    "This project is linked to another account. Sign in to that account to save or share it in the cloud, or save a separate copy on this device. Comments from the other account will not be included.": "このプロジェクトは別のアカウントに関連付けられています。クラウドに保存または共有するにはそのアカウントにサインインするか、このデバイスに別のコピーを保存してください。別のアカウントのコメントは含まれません。",
    "Comments unavailable · Learn more": "コメントを利用できません · 詳細",
    "This project is linked to another account, so it cannot be saved to this account’s cloud.": "このプロジェクトは別のアカウントに関連付けられているため、現在のアカウントのクラウドには保存できません。",
    "Saved on this device. This project is linked to another account, so it cannot be saved to this account’s cloud.": "このデバイスに保存しました。このプロジェクトは別のアカウントに関連付けられているため、現在のアカウントのクラウドには保存できません。",
    "The copy could not be saved. Your original project is unchanged.": "コピーを保存できませんでした。元のプロジェクトは変更されていません。",
    "This project cannot be copied from its listen-only version.": "試聴専用バージョンからはプロジェクトをコピーできません。",
    "Saved a separate copy: {name}": "別のコピーを保存しました: {name}",
    "Loading locations…": "保存先を読み込み中…",
    "Could not load locations. Retry": "保存先を読み込めませんでした。再試行",
    "Choose a version": "バージョンを選ぶ",
    "Saved to cloud": "クラウドに保存済み",
    "This project changed on this device and in the cloud. Your device copy is saved. Open the cloud version, or save your changes as a separate project.": "このプロジェクトはデバイスとクラウドの両方で変更されました。デバイスの作業内容は保存されています。クラウド版を開くか、デバイスの変更を別のプロジェクトとして保存してください。",
    "Free Local Projects: {count} of {limit} used": "無料ローカルプロジェクト：{count}/{limit}件使用",
    "Access to this space has expired. Contact your school or studio administrator to restore it.": "このスペースの利用期間が終了しました。利用を再開するには、学校またはスタジオの管理者にお問い合わせください。",
    "Editing is paused for this space. Ask your school or studio administrator to check its subscription or access.": "このスペースでは現在編集できません。学校またはスタジオの管理者に、サブスクリプションやアクセス権の確認を依頼してください。",
    "You have view-only access to this space. Contact your school or studio administrator if you need to edit.": "このスペースは閲覧のみ可能です。編集が必要な場合は、学校またはスタジオの管理者にお問い合わせください。",
    "All locations": "すべての場所",
    "Location": "場所",
    "Create project in": "プロジェクトの保存先",
    "This location is no longer available.": "この場所は利用できなくなりました。",

    "My Projects": "マイプロジェクト",
    "Add projects": "プロジェクトを追加",
    "Sync failed · Retry": "同期できませんでした · 再試行",
    "Saved on this device · Cloud save pending": "このデバイスに保存済み · クラウド保存待ち",
    "Saved on this device · Cloud project limit reached": "このデバイスに保存済み · クラウドのプロジェクト数が上限に達しました",
    "Saved on this device · Cloud storage full": "このデバイスに保存済み · クラウドの容量が不足しています",
    "Saved on this device · Cloud save paused": "このデバイスに保存済み · クラウド保存を一時停止中",
    "Download to open": "ダウンロードして開く",
    "Delete Project": "プロジェクトを削除",
    "Last saved to cloud": "最終クラウド保存",
    "Storage": "ストレージ",
    "Free up device space. Your projects stay in the cloud.": "デバイスの空き容量を増やせます。プロジェクトはクラウドに残ります。",
    "Sync before removing from this device.": "このデバイスから削除する前に同期してください。",
    "No projects on this device.": "このデバイスにプロジェクトはありません。",
    "Could not load cloud projects. Retry": "クラウドのプロジェクトを読み込めませんでした。再試行",
    "Connect to the cloud before deleting this project.": "このプロジェクトを削除するにはクラウドに接続してください。",
    "Local files and history for “{name}” will be removed. The cloud copy stays in your library. Download it again to open it.": "「{name}」のローカルファイルと履歴を削除します。クラウドのコピーはライブラリに残ります。開くには再ダウンロードしてください。",
    "Delete {count} projects from your library and cloud across devices?": "すべてのデバイスのライブラリとクラウドから{count}件のプロジェクトを削除しますか？",
    "Only the Owner can rename a cloud project.": "クラウドプロジェクトの名前を変更できるのはオーナーのみです。",
    "Project renamed in cloud. The device title could not be updated.": "クラウドのプロジェクト名を変更しました。端末の名前は更新できませんでした。",
    "Preparing to share…": "共有の準備中…",
    "Preparing audio for sharing…": "共有用のオーディオを準備中…",
    "On devices missing plugins, the affected instruments are silent and effects are skipped. Prepare audio to share the full sound.": "プラグインがない端末では、該当する音源は無音になり、エフェクトは適用されません。元のサウンドを共有するにはオーディオを準備してください。",
    "Sharing preparation could not be recorded on this device. Check available storage, then retry. Your local work and any completed publications are kept.": "この端末に共有の準備情報を記録できませんでした。空き容量を確認して、もう一度お試しください。端末上の作業と公開済みの内容は保持されます。",
    "The project could not be packaged. Check the project files and available device storage, then try again. Your local work is kept.": "プロジェクトをパッケージ化できませんでした。プロジェクトファイルと端末の空き容量を確認して、もう一度お試しください。端末上の作業は保持されます。",
    "This project contains unsupported or damaged data. Open and save it, then try sharing again. Your local work is kept.": "このプロジェクトには未対応または破損したデータが含まれています。開いて保存してから、もう一度共有してください。端末上の作業は保持されます。",
    " · Opening…": " · 開いています…",
    " · Owner": " · オーナー",
    " · Saving to cloud…": " · クラウドに保存中…",
    "A Viewer source cannot be published.": "閲覧専用のプロジェクトは公開できません。",
    "A cloud save is finishing. Retry Remove from Device after it completes.":
        "クラウド保存中です。完了後に「デバイスから削除」を再試行してください。",
    "A cloud save is finishing. Your device draft is kept. Try again when it completes.":
        "クラウド保存中です。デバイスの下書きは保持されています。完了後に再試行してください。",
    "A cloud save is in progress. Wait before preparing another.":
        "クラウド保存中です。完了してから次の保存を準備してください。",
    "A cloud save is still finishing. Retry opening this project after it completes.":
        "クラウドへの保存中です。完了後にもう一度開いてください。",
    "A family member advanced its working base during preparation. Its work is kept.":
        "準備中にミックスの基準バージョンが変わりました。作業内容は保持されています。",
    "A newer cloud revision is available": "新しいクラウドバージョンがあります",
    "A newer cloud revision is available · Device draft kept":
        "新しいクラウドバージョンあり · デバイスの下書きは保持済み",
    "A newer cloud revision is available. Your device draft and its working base are kept.":
        "新しいクラウドバージョンがあります。デバイスの下書きと基準バージョンは保持されています。",
    "A newer cloud version exists": "新しいクラウドバージョンがあります",
    "A retained family member has an invalid binding. Files are kept.":
        "保持されたミックスの関連付けが無効です。ファイルは保持されています。",
    "A saved Frozen mix has a different cloud association. Its content is kept.":
        "保存済みのフリーズミックスは別のクラウドプロジェクトに関連付けられています。内容は保持されています。",
    "A saved family member changed identity. Its content is kept.":
        "保存済みミックスの識別情報が変わりました。内容は保持されています。",
    "AI prompt": "AIへの指示",
    "Access change confirmed. Refreshing current access.":
        "権限の変更を確認しました。現在の権限を更新しています。",
    "Access changed · Retry draft recovery": "権限が変更されました · 下書きの復旧を再試行",
    "Access changed · Save a copy to keep editing":
        "権限が変更されました · 編集を続けるにはコピーを保存",
    "Access changed. Device cache protection needs recovery; its files are kept.":
        "権限が変わりました。デバイス上のコピーの保護情報の復旧が必要です。ファイルは保持されています。",
    "Access check unavailable · Device work kept · Retry Refresh access":
        "権限を確認できません · デバイスの作業は保持済み · 権限の更新を再試行",
    "Access check unavailable · Refresh access to retry":
        "権限を確認できません · 権限を更新して再試行",
    "Access checking timed out.": "権限の確認がタイムアウトしました。",
    "Access checking was cancelled.": "権限の確認がキャンセルされました。",
    "Access could not be verified · Refresh access to retry":
        "権限を確認できませんでした · 権限を更新して再試行",
    "Access could not be verified. Sign in to the invited account or retry. Your device work is kept.":
        "アクセス権を確認できませんでした。招待されたアカウントでログインするか、再試行してください。デバイス上の作業は保持されています。",
    "Access request cancelled.": "アクセス権のリクエストがキャンセルされました。",
    "Access verified": "権限を確認済み",
    "Access was granted. Reopen the project to verify and use it.":
        "権限が付与されました。プロジェクトを開き直して確認してください。",
    "Add an audio clip before detecting project BPM.":
        "プロジェクトのBPMを検出するには、先にオーディオクリップを追加してください。",
    "All channels": "すべてのチャンネル",
    "An access request is already pending.": "承認待ちのリクエストがあります。",
    "An audio asset changed while preparing this save. Retry.":
        "保存の準備中にオーディオファイルが変わりました。再試行してください。",
    "An audio asset required by this snapshot is missing. Your local work is kept.":
        "スナップショットに必要なオーディオファイルがありません。デバイス上の作業は保持されています。",
    "Anyone with the link": "リンクを知っている全員",
    "Anyone with the link can view after signing in. Edit requires direct access.":
        "リンクを知っているユーザーはログイン後に閲覧できます。編集には直接付与された権限が必要です。",
    "Approve": "承認",
    "Ask the Owner for access to this project.": "オーナーにプロジェクトへのアクセス権をリクエストします。",
    "Ask the Owner for permission to edit this project.":
        "オーナーにプロジェクトの編集権限をリクエストします。",
    "Audio Routing": "オーディオルーティング",
    "Authenticated cloud downloads are disabled.": "認証付きクラウドダウンロードは無効です。",
    "Authenticated cloud downloads are not configured.":
        "認証付きクラウドダウンロードが設定されていません。",
    "Authenticated cloud downloads are temporarily disabled. Your local project is still available.":
        "クラウドダウンロードは一時的に無効です。デバイス上のプロジェクトは引き続き利用できます。",
    "Auto Detect Project BPM": "プロジェクトのBPMを自動検出",
    "Auto cloud saves": "クラウドに自動保存",
    "Auto deferred": "自動保存を保留中",
    "Auto paused": "自動保存は一時停止中",
    "Auto retrying": "自動保存を再試行中",
    "Auto save deferred until the editor is ready.":
        "エディターの準備ができるまで自動保存を保留します。",
    "Auto save deferred.": "自動保存を保留しています。",
    "Bleed risk is low for the current route.":
        "現在の経路では再生音が録音に混入するリスクは低くなっています。",
    "Bleed risk: speaker playback may be captured by the recording input.":
        "混入に注意: スピーカーの再生音が録音される場合があります。",
    "Browse": "ブラウズ",
    "Browse source": "表示元",
    "Cached access refresh timed out.": "デバイス上のコピーの権限確認がタイムアウトしました。",
    "Can Edit": "編集可能",
    "Cancel cloud save": "クラウド保存をキャンセル",
    "Cancel upload": "アップロードをキャンセル",
    "Cancellation unconfirmed · Retry to check the same save":
        "キャンセル未確認 · 同じ保存を再試行して確認",
    "Change access": "権限を変更",
    "Change {value1} from {value2} to {value3} access?":
        "{value1}の権限を{value2}から{value3}に変更しますか？",
    "Channel": "チャンネル",
    "Checking access…": "権限を確認中…",
    "Checking cloud save…": "クラウド保存を確認中…",
    "Choose Approve or Decline for this project.":
        "このプロジェクトへのリクエストを承認または拒否してください。",
    "Choose View or Edit access.": "閲覧または編集権限を選んでください。",
    "Choose a collaborator’s View or Edit access.": "共同作業者の閲覧または編集権限を選んでください。",
    "Clear search": "検索をクリア",
    "Cloud access could not be refreshed. Opened this device copy in View Only.":
        "クラウドの権限を確認できませんでした。デバイス上のコピーを閲覧専用で開きました。",
    "Cloud access could not be refreshed. This device draft uses your last verified Edit access; changes stay on this device.":
        "クラウドの権限を確認できませんでした。最後に確認した編集権限を使用します。変更はこのデバイスにのみ保存されます。",
    "Cloud access is temporarily unavailable. Please retry.":
        "現在クラウドにアクセスできません。再試行してください。",
    "Cloud access removed · Save a copy to keep editing":
        "クラウドの権限は削除されました · 編集を続けるにはコピーを保存",
    "Cloud authorization failed. Please retry.": "クラウドの認証に失敗しました。再試行してください。",
    "Cloud download URL was not returned.": "クラウドのダウンロードURLを取得できませんでした。",
    "Cloud download failed. Please retry.": "クラウドダウンロードに失敗しました。再試行してください。",
    "Cloud download metadata did not match. Please retry.":
        "クラウドのダウンロード情報が一致しません。再試行してください。",
    "Cloud downloads are temporarily disabled.": "クラウドダウンロードは一時的に無効です。",
    "Cloud downloads are temporarily disabled. Opened the copy on this device.":
        "クラウドダウンロードは一時的に無効のため、デバイス上のコピーを開きました。",
    "Cloud families could not be loaded. Retry.":
        "クラウドのプロジェクトファミリーを読み込めませんでした。再試行してください。",
    "Cloud opening was cancelled. Please try again.":
        "クラウドプロジェクトを開く操作がキャンセルされました。再試行してください。",
    "Cloud project": "クラウドプロジェクト",
    "Cloud project changed": "クラウドプロジェクトが変更されました",
    "Cloud publication could not be confirmed. Your work is kept. Retry to check its outcome.":
        "クラウドへの公開結果を確認できませんでした。作業は保持されています。再試行して結果を確認してください。",
    "Cloud publication is disabled. Your work is kept.":
        "クラウドへの公開は無効です。作業は保持されています。",
    "Cloud publication is temporarily disabled. Your local work is kept.":
        "クラウドへの公開は一時的に無効です。デバイス上の作業は保持されています。",
    "Cloud publication returned invalid data. Retry this save.":
        "クラウド公開の応答が無効です。この保存を再試行してください。",
    "Cloud response timed out.": "クラウドの応答がタイムアウトしました。",
    "Cloud save cancelled · Device draft kept":
        "クラウド保存をキャンセルしました · デバイスの下書きは保持済み",
    "Cloud save could not be confirmed. Retry the same save.":
        "クラウド保存を確認できませんでした。同じ保存を再試行してください。",
    "Cloud save could not be confirmed. Your work is kept.":
        "クラウド保存を確認できませんでした。作業は保持されています。",
    "Cloud save deferred until playback or recording stops.":
        "再生または録音が停止するまでクラウド保存を保留します。",
    "Cloud save mode unavailable · Device draft kept":
        "クラウド保存モードを利用できません · デバイスの下書きは保持済み",
    "Cloud save needs confirmation · Recover save": "クラウド保存の確認が必要です · 保存を復旧",
    "Cloud save unavailable. Your device draft is kept.":
        "クラウド保存を利用できません。デバイスの下書きは保持されています。",
    "Cloud saving is disabled. Your device draft and upload intent are kept.":
        "クラウド保存は無効です。デバイスの下書きとアップロードの復旧情報は保持されています。",
    "Cloud storage accounting needs preparation. Your local work is kept; please contact support.":
        "クラウド容量の集計準備が必要です。デバイス上の作業は保持されています。サポートにお問い合わせください。",
    "Cloud updates paused": "クラウド更新は一時停止中",
    "Cloud upload URL was not returned.": "クラウドのアップロードURLを取得できませんでした。",
    "Collapse mixes": "ミックスを折りたたむ",
    "Copy invitation link": "招待リンクをコピー",
    "Could not apply audio device settings": "オーディオデバイスの設定を適用できませんでした",
    "Could not detect project BPM.": "プロジェクトのBPMを検出できませんでした。",
    "Could not load shared projects. Please retry.":
        "共有プロジェクトを読み込めませんでした。再試行してください。",
    "Could not open shared project": "共有プロジェクトを開けませんでした",
    "Could not open this shared project. Please retry.":
        "この共有プロジェクトを開けませんでした。再試行してください。",
    "Could not retain the project destination.": "プロジェクトのリンク先を保持できませんでした。",
    "Could not show the saved export.": "書き出したファイルを表示できませんでした。",
    "Could not verify project sharing. Please retry.":
        "プロジェクトの共有を確認できませんでした。再試行してください。",
    "Create Frozen mix in shared project": "共有プロジェクトにフリーズミックスを作成",
    "Current Edit access is required to create a shared Frozen mix.":
        "共有フリーズミックスを作成するには、現在有効な編集権限が必要です。",
    "Current access does not need this request. Refresh access.":
        "現在の権限では、このリクエストは不要です。権限を更新してください。",
    "Current compatible audio is required. Open this project with its plugins and prepare it first.":
        "最新の互換オーディオが必要です。必要なプラグインがある環境でプロジェクトを開き、先に準備してください。",
    "Current project access could not be verified. Your draft is kept.":
        "現在のプロジェクトの権限を確認できませんでした。下書きは保持されています。",
    "Decision confirmed. The list reflects current requests.":
        "処理結果を確認しました。現在のリクエスト一覧を表示しています。",
    "Decline": "拒否",
    "Decline the request from": "次のユーザーのリクエストを拒否:",
    "Decline the request from {name}?": "{name}のリクエストを拒否しますか？",
    "Delete this mix": "このミックスを削除",
    "Delete this mix from cloud?": "このミックスをクラウドから削除しますか？",
    "Delete whole song": "曲全体を削除",
    "Delete whole song from cloud?": "曲全体をクラウドから削除しますか？",
    "Deleted from cloud; Recent cleanup needs Retry. Device files are kept.":
        "クラウドから削除しました。最近使った項目の整理を再試行する必要があります。デバイス上のファイルは保持されています。",
    "Demo": "デモ",
    "Demos": "デモ",
    "Detecting project BPM...": "プロジェクトのBPMを検出中…",
    "Device copy needs recovery": "デバイス上のコピーの復旧が必要",
    "Device draft": "デバイスの下書き",
    "Device draft kept": "デバイスの下書きは保持済み",
    "Device sync needs recovery": "デバイスの同期情報の復旧が必要",
    "Disable link": "リンクを無効にする",
    "Disable this link? People without direct access will no longer be able to download or request access.":
        "リンクを無効にしますか？直接権限を付与されていないユーザーは、ダウンロードやアクセス権のリクエストができなくなります。",
    "Draft assets changed while preserving work. Retry.":
        "作業の保護中に下書きのファイルが変わりました。再試行してください。",
    "Draft backup changed. Files are kept.": "下書きのバックアップが変わりました。ファイルは保持されています。",
    "Draft destination changed. Files are kept.":
        "下書きの保存先が変わりました。ファイルは保持されています。",
    "Draft recovery failed; keep this window open and retry recovery.":
        "下書きの復旧に失敗しました。この画面を開いたまま復旧を再試行してください。",
    "Draft replacement binding changed. Files are kept.":
        "下書きの置き換え先の関連付けが変わりました。ファイルは保持されています。",
    "Draft replacement is incomplete. Files are kept.":
        "下書きの置き換えは未完了です。ファイルは保持されています。",
    "Draft replacement outcome is uncertain. Files are kept.":
        "下書きの置き換え結果が未確認です。ファイルは保持されています。",
    "Draft restore is uncertain. Files are kept.":
        "下書きの復元結果が未確認です。ファイルは保持されています。",
    "Edit": "編集",
    "Edit access": "編集権限",
    "Edit access available · Reopen the project to verify it":
        "編集権限が利用可能です · 開き直して確認してください",
    "Edit access changed. Private draft recovery needs attention; the source stays protected.":
        "編集権限が変わりました。個人用の下書きの復旧が必要です。元のプロジェクトは保護されています。",
    "Edit access granted": "編集権限が付与されました",
    "Edit access is no longer available. Your device draft is kept; save an independent copy.":
        "編集権限がなくなりました。デバイスの下書きは保持されています。独立したコピーを保存してください。",
    "Edit access is no longer available. Your draft is kept; save an independent copy to continue editing.":
        "編集権限がなくなりました。下書きは保持されています。編集を続けるには独立したコピーを保存してください。",
    "Edit access is unavailable": "編集権限を利用できません",
    "Edit access is unavailable in this build.": "このバージョンでは編集権限を利用できません。",
    "Edit access request pending": "編集権限のリクエストは承認待ちです",
    "Edit access requests are unavailable in this build.":
        "このバージョンでは編集権限をリクエストできません。",
    "Edit invitations are unavailable in this build.": "このバージョンでは編集権限で招待できません。",
    "Editing and future cloud saves will stop when access is checked. Downloaded work may remain.":
        "権限の確認時に編集と以後のクラウド保存が停止します。ダウンロード済みの作業は残る場合があります。",
    "Editor Auto saving is disabled. Your device draft is kept.":
        "編集者の自動保存は無効です。デバイスの下書きは保持されています。",
    "Editor cloud saving is temporarily disabled. Your device draft is kept.":
        "編集者のクラウド保存は一時的に無効です。デバイスの下書きは保持されています。",
    "Enable link": "リンクを有効にする",
    "Enable the link before copying.": "コピーする前にリンクを有効にしてください。",
    "Enter a username or email address.": "ユーザー名またはメールアドレスを入力してください。",
    "Enter a valid username or email.": "有効なユーザー名またはメールアドレスを入力してください。",
    "Export again": "もう一度書き出す",
    "Export audio": "オーディオを書き出す",
    "Export progress": "書き出しの進行状況",
    "Export project": "プロジェクトを書き出す",
    "Export your project into WAV, MP3, FLAC, etc.":
        "プロジェクトをWAV、MP3、FLACなどの形式で書き出します。",
    "Finish Prepare for sharing or Retry before opening the cloud publication. Your local work is available on this device.":
        "共有の準備を完了するか再試行してからクラウド版を開いてください。デバイス上の作業は引き続き利用できます。",
    "Finish access checking or retry draft recovery before saving a copy.":
        "コピーを保存する前に権限確認を完了するか、下書きの復旧を再試行してください。",
    "Finish compatible-version preparation first": "先に互換バージョンの準備を完了してください",
    "Finish draft recovery before leaving this window.":
        "この画面を離れる前に下書きの復旧を完了してください。",
    "Finish draft recovery before saving a copy.": "コピーを保存する前に下書きの復旧を完了してください。",
    "Finish or cancel the pending first publication before renaming or removing this project. Your local work is kept.":
        "名前の変更や削除の前に、保留中の初回公開を完了またはキャンセルしてください。デバイス上の作業は保持されています。",
    "Finish or cancel the cloud save before renaming or removing this project. Your work is kept.":
        "名前の変更や削除の前に、クラウド保存を完了またはキャンセルしてください。作業は保持されています。",
    "Finish or recover the cloud save before renaming this project. Your work is kept.":
        "名前を変更する前にクラウド保存を完了または復旧してください。作業は保持されています。",
    "Finish the retained family preparation first.":
        "保持されたプロジェクトファミリーの共有準備を先に完了してください。",
    "Frozen mix recovered on this device. Your unsaved source work remains open.":
        "フリーズミックスをこのデバイスに復旧しました。元の未保存の作業は開いたままです。",
    "Grant {role} access to {name}?": "{name}に{role}権限を付与しますか？",
    "Grant {value1} access to": "{value1}権限を付与:",
    "Importing recording…": "録音を読み込み中…",
    "Input": "入力",
    "Input monitoring": "入力モニタリング",
    "Invalid cloud group identity.": "クラウドグループの識別情報を確認できません。",
    "Invalid cloud group response.": "クラウドグループの応答を確認できません。",
    "Invalid cloud save intent.": "保存されたクラウド保存情報を確認できません。",
    "Invalid draft recovery": "デバイスの下書きの復元情報を確認できません",
    "Invalid draft recovery time": "下書きの復元日時を確認できません",
    "Invalid draft replacement. Files are kept.":
        "下書きを置き換えられません。ファイルは保持されています。",
    "Invalid link outcome.": "リンク操作の結果を確認できません。",
    "Invalid manifest": "ダウンロード情報を確認できません",
    "Invalid project destination.": "プロジェクトのリンク先が無効です。",
    "Invalid project link.": "このプロジェクトリンクは無効です。",
    "Invalid recovery": "復元情報を確認できません",
    "Invalid request status.": "リクエストの状態を確認できません。",
    "Invalid shared Frozen destination.": "共有フリーズミックスの保存先を確認できません。",
    "Invalid shared access provenance.": "共有アクセス権の確認情報が無効です。",
    "Invalid transfer": "転送情報を確認できません",
    "Invitation confirmed. Current access may have changed since this invitation.":
        "招待を確認しました。招待後に権限が変わっている場合があります。",
    "Invitation link copied.": "招待リンクをコピーしました。",
    "Last opened : {time}": "最終オープン: {time}",
    "Link action cancelled.": "リンクの操作がキャンセルされました。",
    "Link disabled. Direct invitations keep their permissions.":
        "リンクは無効です。直接招待されたユーザーの権限は維持されます。",
    "Link settings changed. Refresh and confirm again.":
        "リンク設定が変わりました。更新して再確認してください。",
    "Link settings changed. Review the current settings and confirm again.":
        "リンク設定が変わりました。現在の設定を確認してから再実行してください。",
    "Link settings confirmed.": "リンク設定を確認しました。",
    "Linked recovery asset": "リンクされた復元用アセットは使用できません",
    "Live mic monitoring is enabled for the current route.":
        "現在の経路ではマイクのリアルタイムモニタリングが有効です。",
    "Live mic monitoring is off for the current route.":
        "現在の経路ではマイクのリアルタイムモニタリングが無効です。",
    "Load more": "さらに表示",
    "Load more mixes": "ミックスをさらに表示",
    "Load more songs": "曲をさらに表示",
    "Loading projects…": "プロジェクトを読み込み中…",
    "MIDI Input Channel": "MIDI入力チャンネル",
    "Manage access": "アクセス権を管理",
    "Manual cloud saves": "クラウドに手動保存",
    "Master Gain": "マスターゲイン",
    "Master Pan": "マスターパン",
    "Mismatched access account": "アクセス権のアカウントが一致しません",
    "Mismatched project access": "プロジェクトのアクセス権が一致しません",
    "Missing bundled source": "バンドルにソースがありません",
    "Missing verified cache acknowledgement": "確認済みキャッシュの保存情報がありません",
    "Mix listing did not advance. Refresh and retry.":
        "ミックス一覧をさらに読み込めませんでした。更新して再試行してください。",
    "Mix metadata is still catching up. Refresh or retry search.":
        "ミックス情報を更新中です。更新するか検索を再試行してください。",
    "Mixes could not be loaded. Retry.": "ミックスを読み込めませんでした。再試行してください。",
    "Monitoring is unavailable for the current audio route.":
        "現在のオーディオ経路ではモニタリングを利用できません。",
    "More than one Frozen candidate needs recovery. Files are kept.":
        "復旧が必要なフリーズミックスが複数あります。ファイルは保持されています。",
    "My Cloud": "マイクラウド",
    "New invitation": "新しい招待",
    "No account found. Check the username or verified email.":
        "アカウントが見つかりません。ユーザー名または認証済みメールアドレスを確認してください。",
    "No collaborators yet.": "共同作業者はまだいません。",
    "No effects": "エフェクトなし",
    "No effects on this row": "このトラックにエフェクトはありません",
    "No matching Frozen recovery intent is available. Files are kept.":
        "一致するフリーズミックスの復旧情報がありません。ファイルは保持されています。",
    "No pending requests.": "承認待ちのリクエストはありません。",
    "No preserved device drafts are available.": "保持されたデバイスの下書きはありません。",
    "No private device draft is available.": "個人用のデバイスの下書きはありません。",
    "No projects shared with you yet.": "共有されたプロジェクトはまだありません。",
    "No selected row": "行が選択されていません",
    "Not on device": "デバイスに未保存",
    "On cloud": "クラウドに保存済み",
    "On device · Cloud update available": "デバイスに保存済み · クラウドに更新あり",
    "On device · No newer cloud version": "デバイスに保存済み · 新しいクラウドバージョンなし",
    "On device · Up to date": "デバイスに保存済み · 最新",
    "On this device": "このデバイス上",
    "Only a current Viewer can request Edit access. Refresh access or reopen the project.":
        "現在閲覧権限のあるユーザーだけが編集権限をリクエストできます。権限を更新するかプロジェクトを開き直してください。",
    "Only a saved personal Original can be prepared.": "保存済みの個人用オリジナルのみ準備できます。",
    "Only invited people can open. Others with an enabled link can request access.":
        "招待されたユーザーのみ開けます。それ以外のユーザーは有効なリンクからアクセス権をリクエストできます。",
    "Only the Owner can delete a shared mix.": "共有ミックスを削除できるのはオーナーのみです。",
    "Only the Owner can delete a shared song.": "共有曲を削除できるのはオーナーのみです。",
    "Only the Owner can manage links.": "リンクを管理できるのはオーナーのみです。",
    "Only the Owner can prepare a local family.":
        "デバイス上のファミリーを準備できるのはオーナーのみです。",
    "Only the owner can change access.": "権限を変更できるのはオーナーのみです。",
    "Only the owner can publish this project.": "このプロジェクトを公開できるのはオーナーのみです。",
    "Only the owner can review requests.": "リクエストを確認できるのはオーナーのみです。",
    "Only the project owner can invite people.": "ユーザーを招待できるのはプロジェクトのオーナーのみです。",
    "Only the project owner can manage access.":
        "アクセス権を管理できるのはプロジェクトのオーナーのみです。",
    "Only the project owner can remove a collaborator.":
        "共同作業者を削除できるのはプロジェクトのオーナーのみです。",
    "Open and save the exact associated personal cloud Original before preparing it.":
        "準備の前に、関連付けられた個人用クラウドオリジナルを開いて保存してください。",
    "Open and save the family Original first.": "ファミリーのオリジナルを先に開いて保存してください。",
    "Open before preparing": "準備の前に開く",
    "Open cloud project {name}, {metadataSummary}":
        "クラウドプロジェクト{name}を開く、{metadataSummary}",
    "Open demo project {name}": "デモプロジェクト{name}を開く",
    "Open in Finder": "Finderで開く",
    "Open latest": "最新版を開く",
    "Open project": "プロジェクトを開く",
    "Open project {name}, {accessibilitySubtitle}":
        "プロジェクト{name}を開く、{accessibilitySubtitle}",
    "Open recent project {name}": "最近使ったプロジェクト{name}を開く",
    "Open remaining mixes": "残りのミックスを開く",
    "Open the Original and resume Prepare for sharing to finish the saved family.":
        "保存済みファミリーの準備を完了するには、オリジナルを開いて共有の準備を再開してください。",
    "Open the most recent preserved device draft as an independent copy? The shared cache and recovery files are kept.":
        "最新の保持された下書きを独立したコピーとして開きますか？共有コピーと復旧ファイルは保持されます。",
    "Open the verified cloud version before preparing this Original.":
        "このオリジナルを準備する前に、検証済みのクラウドバージョンを開いてください。",
    "Open this cloud Original on this device first. Its verified working revision will be used for preparation.":
        "先にこのデバイスでクラウドオリジナルを開いてください。確認済みの作業バージョンを使用して準備します。",
    "Open to verify device access": "開いてデバイスの権限を確認",
    "Other published mixes are available in this song.":
        "この曲には他の公開済みミックスがあります。",
    "Output": "出力",
    "Owned by {owner}": "オーナー: {owner}",
    "Owner": "オーナー",
    "Owner access cannot be removed.": "オーナーの権限は削除できません。",
    "Pending…": "承認待ち…",
    "People in this Project": "プロジェクトの参加者",
    "Please sign in again to download this project.":
        "プロジェクトをダウンロードするには再ログインしてください。",
    "Please sign in again to use project sharing.":
        "プロジェクト共有を利用するには再ログインしてください。",
    "Prepare for sharing": "共有の準備",
    "Preparing Frozen mix…": "フリーズミックスを準備中…",
    "Preparing a verified snapshot…": "検証済みスナップショットを準備中…",
    "Preparing cloud save…": "クラウド保存を準備中…",
    "Previous removal confirmed. Current access may have changed.":
        "以前の権限削除を確認しました。現在の権限は変わっている場合があります。",
    "Project Access": "アクセス権",
    "Project BPM detected and set to": "検出したプロジェクトのBPMに設定:",
    "Project access changed. Retry this save to confirm its outcome.":
        "プロジェクトの権限が変わりました。この保存を再試行して結果を確認してください。",
    "Project access changed. Your device copy is kept.":
        "プロジェクトの権限が変わりました。デバイス上のコピーは保持されています。",
    "Project access is unavailable. Please retry.":
        "プロジェクトにアクセスできません。再試行してください。",
    "Project actions": "プロジェクトの操作",
    "Project assets changed while preparing. Retry.":
        "準備中にプロジェクトのファイルが変わりました。再試行してください。",
    "Project invitation links are temporarily disabled.":
        "プロジェクトの招待リンクは一時的に無効です。",
    "Project link access is unavailable.": "プロジェクトのリンクを利用できません。",
    "Project link configuration changed. Please contact support.":
        "プロジェクトのリンク設定が変わりました。サポートにお問い合わせください。",
    "Project links are disabled.": "プロジェクトのリンクは無効です。",
    "Project links are not configured.": "プロジェクトのリンクが設定されていません。",
    "Project opening was cancelled.": "プロジェクトを開く操作がキャンセルされました。",
    "Project opening was cancelled. Your draft is kept.":
        "プロジェクトを開く操作がキャンセルされました。下書きは保持されています。",
    "Project options": "プロジェクトのオプション",
    "Project session changed.": "プロジェクトのセッションが変わりました。",
    "Project sharing is not configured.": "プロジェクト共有が設定されていません。",
    "Project sharing is temporarily disabled.": "プロジェクト共有は一時的に無効です。",
    "Project sharing is temporarily unavailable.": "現在プロジェクト共有を利用できません。",
    "Project sharing is unavailable. Please retry.":
        "プロジェクト共有を利用できません。再試行してください。",
    "Project sharing is unavailable. Retry to confirm its outcome.":
        "プロジェクト共有を利用できません。再試行して結果を確認してください。",
    "Project sharing returned invalid data. Please retry.":
        "プロジェクト共有の応答が無効です。再試行してください。",
    "Project sharing was cancelled.": "プロジェクト共有がキャンセルされました。",
    "Projects you open on this device appear here.":
        "このデバイスで開いたプロジェクトがここに表示されます。",
    "Publish this Original and its saved Frozen mixes before inviting people. Preparing does not grant access.":
        "招待の前に、このオリジナルと保存済みフリーズミックスを公開してください。準備だけでは権限は付与されません。",
    "Published members are kept. A Frozen mix still needs publication or local acknowledgement; retry preparation.":
        "公開済みミックスは保持されています。フリーズミックスの公開またはデバイスへの反映が必要です。準備を再試行してください。",
    "Published project": "公開済みプロジェクト",
    "Published to cloud.": "クラウドに公開しました。",
    "Published. Newer local changes remain on this device.":
        "公開しました。その後の変更はこのデバイスに残っています。",
    "Published. Reopen the project to refresh this editor’s cloud status.":
        "公開しました。プロジェクトを開き直してクラウドの状態を更新してください。",
    "Published; Retry to recover local sync metadata":
        "公開済み · デバイスの同期情報の復旧を再試行",
    "Published; local member recovery needs Retry. Your candidate and receipt are kept.":
        "公開済みです。デバイス上のミックスの復旧を再試行してください。ミックスと公開結果は保持されています。",
    "Published; local sync metadata needs recovery": "公開済み · デバイスの同期情報の復旧が必要",
    "Published; local sync metadata needs recovery.":
        "公開済みです。デバイスの同期情報の復旧が必要です。",
    "Published; local sync metadata needs recovery. Retry Prepare for sharing.":
        "公開済みです。デバイスの同期情報の復旧が必要です。共有の準備を再試行してください。",
    "Published; local sync metadata needs recovery. Retry to confirm.":
        "公開済みです。デバイスの同期情報の復旧が必要です。再試行して確認してください。",
    "Published; local sync metadata needs recovery. Retry to record the confirmed result.":
        "公開済みです。デバイスの同期情報の復旧が必要です。再試行して確定した結果を反映してください。",
    "Publishing cloud revision…": "クラウドバージョンを公開中…",
    "Publishing mix {current} of {total}: {status}":
        "ミックス{current}/{total}を公開中: {status}",
    "Publishing mix {current} of {total}…": "ミックス{current}/{total}を公開中…",
    "Recent": "最近使った項目",
    "Recent history is unavailable. Your projects are available in Browse.":
        "最近使った項目を利用できません。ブラウズからプロジェクトを開けます。",
    "Recipient caches cannot create cloud Originals.":
        "共有されたデバイス上のコピーからクラウドオリジナルは作成できません。",
    "Record target": "録音先",
    "Recording the published revision…": "公開済みバージョンを反映中…",
    "Recover cloud save": "クラウド保存を復旧",
    "Recover device draft": "デバイスの下書きを復旧",
    "Recover device drafts": "デバイスの下書きを復旧",
    "Recover instead of cache": "デバイス上のコピーと置き換えて復旧",
    "Recover the first publication with the account that started it. Legacy upload is unavailable for this pending save.":
        "初回公開を開始したアカウントで復旧してください。この保留中の保存には旧アップロード方式を使用できません。",
    "Recovering Frozen mix…": "フリーズミックスを復旧中…",
    "Recovery was cancelled.": "復旧がキャンセルされました。",
    "Refresh Cloud to open the latest version. Your device work is kept.":
        "最新版を開くにはクラウドを更新してください。デバイス上の作業は保持されています。",
    "Refresh access": "権限を更新",
    "Refresh link settings": "リンク設定を更新",
    "Refresh people": "参加者を更新",
    "Refresh request status": "リクエストの状態を更新",
    "Removal confirmed.": "権限の削除を確認しました。",
    "Remove access": "アクセス権を削除",
    "Remove from view": "一覧から削除",
    "Remove another device project before recovering this draft.":
        "この下書きを復旧するには、デバイス上の別のプロジェクトを削除してください。",
    "Remove from Device": "デバイスから削除",
    "Remove {value1} access for {label}?": "{label}の{value1}権限を削除しますか？",
    "Replace": "置き換え",
    "Replace this link? The previous link will stop working. Direct invitations remain.":
        "リンクをリセットしますか？以前のリンクは使用できなくなります。直接の招待は維持されます。",
    "Request Edit Access": "編集権限をリクエスト",
    "Request access": "アクセス権をリクエスト",
    "Request again": "もう一度リクエスト",
    "Request review cancelled.": "リクエストの確認がキャンセルされました。",
    "Requests Edit access": "編集権限のリクエスト",
    "Requests access": "アクセス権のリクエスト",
    "Reserving cloud storage…": "クラウド容量を確保中…",
    "Reset link": "リンクをリセット",
    "Resize or collapse right panel": "右パネルのサイズ変更または折りたたみ",
    "Resolve cloud conflict": "クラウドの競合を解決",
    "Response too large": "応答が大きすぎます",
    "Restricted": "制限付き",
    "Retry Frozen mix recovery": "フリーズミックスの復旧を再試行",
    "Retry access change for {value1}": "{value1}の権限変更を再試行",
    "Retry cloud families": "クラウドファミリーを再読み込み",
    "Retry draft recovery": "下書きの復旧を再試行",
    "Retry in {seconds}s.": "{seconds}秒後に再試行してください。",
    "Retry invitation": "招待を再試行",
    "Retry link action": "リンクの操作を再試行",
    "Retry people list": "参加者一覧を再読み込み",
    "Retry removal for {value1}": "{value1}の権限削除を再試行",
    "Retry request": "リクエストを再試行",
    "Retry request list": "リクエスト一覧を再読み込み",
    "Retry search": "検索を再試行",
    "Retry to confirm this cloud save. Your local work is kept.":
        "クラウド保存を確認するには再試行してください。デバイス上の作業は保持されています。",
    "Retry {decision} for {value1}": "{value1}のリクエストの{decision}を再試行",
    "Review Requests": "リクエストを確認",
    "Sample Buffer Size": "サンプルバッファサイズ",
    "Sample Rate": "サンプルレート",
    "Save a copy": "コピーを保存",
    "Save an independent copy to keep editing.": "編集を続けるには独立したコピーを保存してください。",
    "Save an independent rendered copy to edit": "編集するにはレンダリング済みの独立したコピーを保存",
    "Save an independent rendered copy to edit this project.":
        "このプロジェクトを編集するには、レンダリング済みの独立したコピーを保存してください。",
    "Save project export": "書き出したプロジェクトを保存",
    "Save to cloud": "クラウドに保存",
    "Saved on this device": "このデバイスに保存済み",
    "Saving to cloud…": "クラウドに保存中…",
    "Scroll timeline left": "タイムラインを左にスクロール",
    "Scroll timeline right": "タイムラインを右にスクロール",
    "Search instruments": "楽器を検索",
    "Searching mixes…": "ミックスを検索中…",
    "Select an effect": "エフェクトを選択",
    "Selected input device is not available.": "選択した入力デバイスを利用できません。",
    "Send invitation": "招待を送信",
    "Share project": "プロジェクトを共有",
    "Share your project, collab with others.": "プロジェクトを共有して共同作業しましょう。",
    "Share | Export": "共有・出力",
    "Shared device recovery needs attention. Its files are kept.":
        "共有されたデバイス上のコピーの復旧が必要です。ファイルは保持されています。",
    "Shared editing is not available in this build. Your local work is kept.":
        "このバージョンでは共有編集を利用できません。デバイス上の作業は保持されています。",
    "Shared project": "共有プロジェクト",
    "Shared with Me": "共有されたプロジェクト",
    "Sharing was cancelled.": "共有がキャンセルされました。",
    "Show demo project thumbnails": "デモプロジェクトをサムネイル表示",
    "Show demo projects as a list": "デモプロジェクトをリスト表示",
    "Show in File Explorer": "エクスプローラーで表示",
    "Show in Files": "ファイルアプリで表示",
    "Show mixes": "ミックスを表示",
    "Sign in again to continue this save.": "この保存を続けるには再ログインしてください。",
    "Sign in to see projects shared with you.": "共有されたプロジェクトを表示するにはログインしてください。",
    "Sign in to the account that owns this project to download it.":
        "ダウンロードするには、このプロジェクトを所有するアカウントでログインしてください。",
    "Sign in to the account that started sharing this local project to recover its save. Your work is kept.":
        "保存を復旧するには、このデバイスのプロジェクトの共有を開始したアカウントでログインしてください。作業は保持されています。",
    "Sign in to the account that started this cloud save to finish it. Your work is kept.":
        "クラウド保存を完了するには、保存を開始したアカウントでログインしてください。作業は保持されています。",
    "Sign in to the account that started this cloud save to recover it. Your local work is kept.":
        "保存を復旧するには、このクラウド保存を開始したアカウントでログインしてください。デバイス上の作業は保持されています。",
    "Snap to grid": "グリッドにスナップ",
    "Some mixes could not be searched.": "一部のミックスを検索できませんでした。",
    "Some mixes could not be searched. Loaded results are kept.":
        "一部のミックスを検索できませんでした。読み込み済みの結果は保持されています。",
    "Source Version History is available only to the Owner.":
        "元のプロジェクトのバージョン履歴を利用できるのはオーナーのみです。",
    "Stop playback or recording and finish compatible-version preparation before saving to cloud.":
        "クラウドに保存する前に再生または録音を停止し、互換バージョンの準備を完了してください。",
    "Stop playback or recording before preparing the save.":
        "保存を準備する前に再生または録音を停止してください。",
    "Stop playback or recording first": "先に再生または録音を停止してください",
    "Stop playback or recording, and finish compatibility preparation before uploading.":
        "アップロードする前に再生または録音を停止し、互換バージョンの準備を完了してください。",
    "Stop recording before changing audio device settings":
        "オーディオデバイスの設定を変更する前に録音を停止してください",
    "Switch account": "アカウントを切り替え",
    "System Default": "システムのデフォルト",
    "System default": "システムのデフォルト",
    "System default input": "システムのデフォルト入力",
    "Tempo and time settings": "テンポと時間の設定",
    "The Frozen mix needs recovery. Your source and candidate are kept.":
        "フリーズミックスの復旧が必要です。元のプロジェクトと準備済みミックスは保持されています。",
    "The Original publication could not be confirmed. Retry this preparation.":
        "オリジナルの公開を確認できませんでした。準備を再試行してください。",
    "The Owner declined your access request.": "オーナーがアクセス権のリクエストを拒否しました。",
    "The Owner declined your request. Current View access depends on sharing settings.":
        "オーナーがリクエストを拒否しました。現在の閲覧権限は共有設定によって異なります。",
    "The Owner family binding changed. Your mix is kept.":
        "オーナーのファミリーの関連付けが変わりました。ミックスは保持されています。",
    "The bundle was not uploaded. Retry this save.":
        "プロジェクトのバンドルがアップロードされませんでした。保存を再試行してください。",
    "The cache changed. Confirm recovery again.":
        "デバイス上のコピーが変わりました。復旧を再確認してください。",
    "The cloud download manifest was invalid. Please retry.":
        "クラウドのダウンロード情報が無効です。再試行してください。",
    "The cloud project changed. Your local work is kept. Open latest, save a copy, or cancel.":
        "クラウドプロジェクトが変わりました。デバイス上の作業は保持されています。最新版を開く、コピーを保存、またはキャンセルを選んでください。",
    "The cloud project download was incomplete or corrupted. Please retry.":
        "クラウドプロジェクトのダウンロードが不完全か破損しています。再試行してください。",
    "The cloud save is still recovering. Your local work is kept; retry opening shortly.":
        "クラウド保存を復旧中です。デバイス上の作業は保持されています。しばらくしてから開き直してください。",
    "The cloud upload returned invalid data. Your local work is kept.":
        "クラウドアップロードの応答が無効です。デバイス上の作業は保持されています。",
    "The copy could not be opened. Your source work is kept.":
        "コピーを開けませんでした。元の作業は保持されています。",
    "The device cache changed. Confirm removal again.":
        "デバイス上のコピーが変わりました。削除を再確認してください。",
    "The device copy could not be saved. Your source is kept.":
        "デバイス上のコピーを保存できませんでした。元のプロジェクトは保持されています。",
    "The device copy was saved. Cloud opening needs Retry; both projects are kept.":
        "デバイス上のコピーを保存しました。クラウドを開く操作を再試行してください。両方のプロジェクトは保持されています。",
    "The device draft changed. Its files are kept.":
        "デバイスの下書きが変わりました。ファイルは保持されています。",
    "The device draft could not be recovered. Its files are kept.":
        "デバイスの下書きを復旧できませんでした。ファイルは保持されています。",
    "The download expired. Please retry.": "ダウンロードの有効期限が切れました。再試行してください。",
    "The draft association changed. Its files are kept.":
        "下書きの関連付けが変わりました。ファイルは保持されています。",
    "The draft changed while preserving work. Retry.":
        "作業の保護中に下書きが変わりました。再試行してください。",
    "The draft exceeds safe recovery limits. Its files are kept.":
        "下書きが安全な復旧の上限を超えています。ファイルは保持されています。",
    "The draft state does not match this cache.": "下書きの状態がこのデバイス上のコピーと一致しません。",
    "The draft was recovered. Device cache cleanup will retry on reopening.":
        "下書きを復旧しました。開き直したときにデバイス上のコピーの整理を再試行します。",
    "The editor is not ready to save.": "エディターはまだ保存する準備ができていません。",
    "The family binding changed. Saved work is kept.":
        "ファミリーの関連付けが変わりました。保存済みの作業は保持されています。",
    "The first-publication intent needs recovery. Local files are kept.":
        "初回公開の情報の復旧が必要です。デバイス上のファイルは保持されています。",
    "The independent copy was created. Finish draft recovery before leaving this window.":
        "独立したコピーを作成しました。この画面を離れる前に下書きの復旧を完了してください。",
    "The invitation changed. Start a new invitation.":
        "招待情報が変わりました。新しい招待を開始してください。",
    "The link is disabled. Enable it before copying.":
        "リンクは無効です。コピーする前に有効にしてください。",
    "The new mix needs verified local recovery.": "新しいミックスには検証付きのデバイス復旧が必要です。",
    "The open project changed. Reopen it before sharing.":
        "開いているプロジェクトが変わりました。共有する前に開き直してください。",
    "The project bundle is too large.": "プロジェクトのバンドルが大きすぎます。",
    "The project contains too many or oversized assets.":
        "プロジェクトのファイル数が多すぎるか、サイズが大きすぎます。",
    "The project has too many or oversized assets.":
        "プロジェクトのファイル数が多すぎるか、サイズが大きすぎます。",
    "The project list expired. Refresh to load it again.":
        "プロジェクト一覧の有効期限が切れました。更新して読み直してください。",
    "The project owner’s cloud capacity or accounting prevents this save. Your device draft is kept.":
        "プロジェクトのオーナーのクラウド容量または集計状態により保存できません。デバイスの下書きは保持されています。",
    "The published snapshot can be shared. Local changes are uploaded only when you choose to save.":
        "公開済みスナップショットを共有できます。デバイス上の変更は、保存を選んだときにのみアップロードされます。",
    "The recorded publication needs authoritative recovery. Your receipt, bundle and local work are kept. Retry to check the same operation.":
        "公開結果をサーバーで確認して復旧する必要があります。公開結果、バンドル、デバイス上の作業は保持されています。同じ操作を再確認してください。",
    "The removal could not be confirmed. Refresh the people list.":
        "権限の削除を確認できませんでした。参加者一覧を更新してください。",
    "The request timed out. Retry to confirm its outcome.":
        "リクエストがタイムアウトしました。再試行して結果を確認してください。",
    "The retained Frozen candidate needs recovery. Files are kept.":
        "保持されたフリーズミックスの復旧が必要です。ファイルは保持されています。",
    "The retained Frozen mix needs recovery. Files are kept; no new mix will be created.":
        "保持されたフリーズミックスの復旧が必要です。ファイルは保持され、新しいミックスは作成しません。",
    "The retained family preparation needs recovery. Files are kept.":
        "保持されたファミリーの共有準備を復旧する必要があります。ファイルは保持されています。",
    "The retained family preparation needs recovery. Its files are kept.":
        "保持されたファミリーの共有準備を復旧する必要があります。ファイルは保持されています。",
    "The saved publication intent is unavailable. Local files are kept.":
        "保存済みの公開情報を利用できません。デバイス上のファイルは保持されています。",
    "The saved upload bundle is unavailable or changed. Local work is kept.":
        "保存済みのアップロード用バンドルがないか、変更されています。デバイス上の作業は保持されています。",
    "The saved upload intent needs recovery. Local files are kept.":
        "保存済みのアップロード情報の復旧が必要です。デバイス上のファイルは保持されています。",
    "The upload destination or bundle is not valid. Your work is kept.":
        "アップロード先またはバンドルが無効です。作業は保持されています。",
    "The upload intent does not match this local project. Files are retained.":
        "アップロード情報がこのデバイスのプロジェクトと一致しません。ファイルは保持されています。",
    "This Original is not available for sharing under this account.":
        "このアカウントではこのオリジナルを共有できません。",
    "This access action is unavailable on this server. Try again after the sharing service is updated.":
        "このサーバーでは、この権限操作を利用できません。共有サービスの更新後に再試行してください。",
    "This account already has a different access role. Change it in People in this Project.":
        "このアカウントには別の権限が付与されています。「プロジェクトの参加者」で変更してください。",
    "This account already has {value1} access.": "このアカウントにはすでに{value1}権限があります。",
    "This account cannot access the project. Sign in to the invited account or retry.":
        "このアカウントではプロジェクトにアクセスできません。招待されたアカウントでログインするか再試行してください。",
    "This account cannot download this project.":
        "このアカウントではプロジェクトをダウンロードできません。",
    "This account cannot receive Edit access.": "このアカウントに編集権限を付与できません。",
    "This action is unavailable on this server. An update may be required.":
        "このサーバーではこの操作を利用できません。更新が必要な場合があります。",
    "This cloud identity is already in use. Your local work is kept; open the existing cloud version or save an independent copy.": "このクラウドの識別情報はすでに使用されています。デバイス上の作業は保持されています。既存のクラウド版を開くか、独立したコピーを保存してください。",
    "This cloud project is no longer available.": "このクラウドプロジェクトは利用できなくなりました。",
    "This device copy changed. It was kept in View Only; save an independent copy before replacing it.":
        "デバイス上のコピーが変わりました。閲覧専用で保持されています。置き換える前に独立したコピーを保存してください。",
    "This device could not create another row right now.":
        "現在このデバイスでは行を追加できませんでした。",
    "This download path supports personal cloud Originals only.":
        "このダウンロード経路は個人用クラウドオリジナルのみ対応しています。",
    "This draft belongs to another cloud project.":
        "この下書きは別のクラウドプロジェクトに属しています。",
    "This family exceeds the supported preparation inventory.":
        "このファミリーは準備可能なミックス数の上限を超えています。",
    "This mix was deleted": "このミックスは削除されました",
    "This person’s access changed. Refresh and confirm again.":
        "このユーザーの権限が変わりました。更新して再確認してください。",
    "This project exceeds the app’s safe bundle import limit (512 MiB).":
        "プロジェクトが安全に読み込めるバンドルの上限（512 MiB）を超えています。",
    "This project is already opening. Please retry.":
        "このプロジェクトはすでに開いています。再試行してください。",
    "This project is not available in the current cloud listing. Retry shortly; its Recent reference is kept.":
        "現在のクラウド一覧にプロジェクトがありません。しばらくしてから再試行してください。最近使った項目は保持されています。",
    "This project is not ready for sharing in this build.":
        "このバージョンでは、このプロジェクトを共有する準備ができていません。",
    "This project link is disabled.": "このプロジェクトのリンクは無効です。",
    "This project link is no longer available.": "このプロジェクトのリンクは利用できなくなりました。",
    "This project needs a verified cloud publication before downloading.":
        "ダウンロードするには、検証済みのクラウド公開が必要です。",
    "This project needs a verified cloud publication before sharing.":
        "共有するには、検証済みのクラウド公開が必要です。",
    "This recovery belongs to another account.": "この復旧情報は別のアカウントのものです。",
    "This removes direct access. Anyone with an enabled View link may still view. Previously downloaded content may remain available.": "直接付与されたアクセス権を削除します。有効な閲覧リンクがあれば、引き続き閲覧できる場合があります。ダウンロード済みの内容は利用できる場合があります。",
    "This request changed. Refresh and confirm again.":
        "このリクエストが変わりました。更新して再確認してください。",
    "This save could not be confirmed. Retry to check its outcome. Your local work is kept.":
        "保存を確認できませんでした。再試行して結果を確認してください。デバイス上の作業は保持されています。",
    "This save exceeds your cloud storage limit.": "この保存はクラウド容量の上限を超えています。",
    "This shared copy needs access verification. Its files have been kept.":
        "この共有コピーの権限確認が必要です。ファイルは保持されています。",
    "This shared project is no longer available.": "この共有プロジェクトは利用できなくなりました。",
    "This upload intent does not match its saved bundle. Your work is kept.":
        "アップロード情報が保存済みバンドルと一致しません。作業は保持されています。",
    "Timeline scrollbar": "タイムラインのスクロールバー",
    "Timeline tool": "タイムラインツール",
    "Too many sharing requests. Please wait before retrying.":
        "共有リクエストが多すぎます。しばらく待ってから再試行してください。",
    "Unavailable": "利用不可",
    "Unavailable account": "利用できないアカウント",
    "Unsaved device changes": "デバイス上の未保存の変更",
    "Unsupported linked asset": "リンクされたアセットはサポートされていません",
    "Up to date in cloud": "クラウドと同期済み",
    "Upload latest changes": "最新の変更をアップロード",
    "Uploading verified snapshot…": "検証済みスナップショットをアップロード中…",
    "Usage limits are not available in this local debug session. Production usage data is served through the LLM proxy.":
        "このローカルのデバッグセッションでは利用上限を確認できません。本番環境の利用データはLLMプロキシ経由で提供されます。",
    "Use the recipient’s unique username.": "宛先の固有のユーザー名を使用してください。",
    "View": "閲覧",
    "View Only": "閲覧専用",
    "View Only · Save a copy to keep editing": "閲覧専用 · 編集を続けるにはコピーを保存",
    "View access": "閲覧権限",
    "View access granted": "閲覧権限が付与されました",
    "Viewer downloads are disabled.": "閲覧者のダウンロードは無効です。",
    "You can play this mix. Use Save a copy to edit a rendered copy on this device.":
        "このミックスを再生できます。このデバイスでレンダリング済みコピーを編集するには「コピーを保存」を使用してください。",
    "You can undo everything after it runs.": "実行後にすべての変更を取り消せます。",
    "Your device draft and its original cloud base were kept.":
        "デバイスの下書きと元のクラウド基準バージョンは保持されています。",
    "Your device draft is kept. Open the latest cloud version or save an independent copy.":
        "デバイスの下書きは保持されています。最新のクラウド版を開くか、独立したコピーを保存してください。",
    "Your device project limit is full. Replace this device cache with the recovered independent draft using the same slot? Cloud access is unchanged, and recovery files are kept.": "デバイス上のプロジェクト数が上限に達しています。同じ枠を使用して、このコピーを復旧した独立した下書きに置き換えますか？クラウドの権限は変更されず、復旧ファイルは保持されます。",
    "Your local project changed while preparing. Retry.":
        "準備中にデバイスのプロジェクトが変わりました。再試行してください。",
    "Your local project limit has been reached.": "デバイス上のプロジェクト数の上限に達しました。",
    "Your local work is kept. Open the latest version to compare, or save an independent copy.":
        "デバイス上の作業は保持されています。最新版を開いて比較するか、独立したコピーを保存してください。",
    "Your previous request is closed. Current access is checked before a new request.":
        "以前のリクエストは終了しています。新しいリクエストの前に現在の権限を確認します。",
    "Your session changed. Your draft is kept in device recovery.":
        "セッションが変わりました。下書きはデバイスの復旧領域に保持されています。",
    "approve": "承認",
    "decline": "拒否",
    "mix": "ミックス",
    "mixes": "ミックス",
    "project owner": "プロジェクトのオーナー",
    "samples": "サンプル",
    "{_progress}\nAny completed mixes are kept. Retry continues the unfinished preparation.":
        "{_progress}\n公開済みのミックスは保持されます。再試行すると未完了の準備を続けます。",
    "{count} Projects": "{count}件のプロジェクト",
    "{publishedMemberCount} {value1}{value2}{value3}":
        "{value1} {publishedMemberCount}件{value2}{value3}",
    "{value1} access granted.": "{value1}権限が付与されました。",
  },
};
