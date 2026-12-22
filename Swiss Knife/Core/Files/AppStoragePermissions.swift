import Darwin
import Foundation

/// When Dopamine elevates the app process to uid 0, files and directories the
/// app writes afterwards are owned by root. On the next normal launch the app
/// runs as mobile and cannot write/delete those files, which produces Cocoa
/// "you don't have permission" errors (e.g. for Gestalt backups).
/// Repair ownership back to the container owner whenever we have root.
nonisolated enum AppStoragePermissions {
    static func repairIfRoot() {
        guard geteuid() == 0 else { return }
        var st = stat()
        guard lstat(NSHomeDirectory(), &st) == 0 else { return }
        let ownerUID = st.st_uid
        let ownerGID = st.st_gid
        let fm = FileManager.default
        guard let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
              let documents = fm.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let roots = [
            support.appendingPathComponent("SwissKnife", isDirectory: true),
            support.appendingPathComponent("SwissKnifeTools", isDirectory: true),
            documents
        ]
        for root in roots {
            repair(root, uid: ownerUID, gid: ownerGID)
        }
    }

    private static func repair(_ url: URL, uid: uid_t, gid: gid_t) {
        var st = stat()
        let path = url.path
        guard lstat(path, &st) == 0 else { return }
        if (st.st_mode & S_IFMT) == S_IFLNK { return }
        chown(path, uid, gid)
        if (st.st_mode & S_IFMT) == S_IFDIR {
            chmod(path, 0o777)
            guard let children = try? FileManager.default.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: nil,
                options: []
            ) else { return }
            for child in children {
                repair(child, uid: uid, gid: gid)
            }
        } else {
            chmod(path, 0o666)
        }
    }
}
