pragma Singleton
import QtQuick
import Quickshell.Services.Pipewire
import qs.theme

// Shared default-sink tracking: used by the volume widget and by BarState's
// volume-pulse watcher so only one PwObjectTracker exists.
QtObject {
    id: root

    readonly property PwNode sink: Pipewire.defaultAudioSink
    readonly property PwObjectTracker tracker: PwObjectTracker {
        objects: [root.sink]
    }

    readonly property real volume: {
        if (!sink?.audio)
            return 0;
        const v = sink.audio.volume;
        return isNaN(v) || v < 0 ? 0 : (v > 1 ? 1 : v);
    }

    readonly property bool muted: root.sink?.audio?.muted ?? false

    readonly property string volumeIcon: {
        if (root.muted || root.volume <= 0)
            return Icons.volumeMuted;
        if (root.volume < 0.33)
            return Icons.volumeLow;
        if (root.volume < 0.66)
            return Icons.volumeMedium;
        return Icons.volumeHigh;
    }
}
