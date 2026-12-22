"""Turns off the simulator services exp. doesn't use, before the simulator's first boot.

A new simulator spends its first minutes setting up widgets, wallpapers, Siri, Health, Screen Time and so on. On
GitHub's 3-core Macs that pushed the load average past 400: the first test waited about 5 minutes, and taps and
prompts were slow enough to fail tests.

launchd in the simulator reads which services are off from a file on the Mac when it starts, so writing that file
before the first boot is enough. (Found by SimSlim, https://github.com/MobAI-App/simslim, which has the full list.)

Usage: quiet_simulator.py <simulator UDID>
"""

import plistlib
import sys
from pathlib import Path

ROOT = Path("/private/var/tmp")

# Left on because exp. or its tests use them: Photos, Calendar, Contacts, Maps, location, notifications, the
# Keychain, background tasks, Vision, the on-device model, and share sheets.
OFF = [
    # Widgets, wallpapers and Live Activities. exp. has none.
    "PosterBoard", "chronod", "liveactivitiesd",
    # Siri and speech. Not modelmanagerd or modelcatalogd: exp. asks them whether the on-device model is there.
    "assistant_cdmd", "assistant_service", "siriactionsd", "siriinferenced", "siriknowledged", "sirittsd",
    "siri.context.service", "siri.acousticsignature", "corespeechd", "voicebankingd", "speechmodeltrainingd",
    "intelligenceplatformd", "intelligencecontextd", "intelligenceflowd", "intelligencetasksd",
    "generativeexperiencesd", "knowledgeconstructiond", "textunderstandingd", "suggestd", "parsecd", "parsec-fbf",
    "proactiveeventtrackerd",
    # Spotlight.
    "searchd", "searchtoold", "spotlightknowledged", "spotlightknowledged.updater",
    # The App Store, push from a server, and music. exp.'s notifications are local.
    "appstored", "appstorecomponentsd", "apsd", "itunescloudd", "itunesstored", "videosubscriptionsd",
    "assetsubscriptiond", "musicd", "amsengagementd",
    # Family Sharing and Screen Time.
    "familycircled", "FamilyControlsAgent", "familynotification", "askpermissiond", "asktod", "ScreenTimeAgent",
    "ScreenTimeSettingsAgent", "UsageTrackingAgent",
    # Health, Home and Fitness.
    "healthd", "healthappd", "healthcontentd", "healtheventsd", "healthrecordsd", "finhealthd", "homed",
    "homeeventsd", "fitcore", "fitcore.session", "fitnesscoachingd", "fitnessintelligenced", "activityawardsd",
    "activitysharingd",
    # News, Weather, Tips and games. Not gamed: tests launch the app slowly without it.
    "newsd", "weatherd", "tipsd", "gamesaved", "GameController.gamecontrollerd",
    # Car, Watch and social features, and device management.
    "carkitd", "sociallayerd", "findmy.findmylocated", "remotemanagementd", "RemoteManagementAgent",
    "managedassetsd",
    # Ads and feedback.
    "ap.adprivacyd", "ap.promotedcontentd", "feedbackd", "geoanalyticsd", "triald",
]


def turn_off(udid, root=ROOT):
    """Adds the services to the simulator's file, keeping whatever it already says about others."""
    path = Path(root) / f"com.apple.CoreSimulator.SimDevice.{udid}" / "disabled.plist"
    entries = plistlib.loads(path.read_bytes()) if path.exists() else {}
    entries.update({f"com.apple.{name}": True for name in OFF})
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    path.write_bytes(plistlib.dumps(entries))
    return path


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    print(f"Turned off {len(OFF)} services in {turn_off(sys.argv[1])}")
