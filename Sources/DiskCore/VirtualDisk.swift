import Foundation

/// Identify storage from host-side metadata only. Never follow a guest mount,
/// open the image, or include both a package and the files inside it.
enum DiskProvider: String {
    case orb = "OrbStack"
    case docker = "Docker Desktop"
    case colima = "Colima"
    case lima = "Lima"

    static func container(_ name: String) -> Self? {
        switch name {
        case ".orbstack", "dev.orbstack": return .orb
        case "com.docker.docker": return .docker
        case ".colima": return .colima
        case ".lima": return .lima
        default: return name.hasSuffix(".dev.orbstack") ? .orb : nil
        }
    }

    static func label(_ node: DiskNode, name: String, provider: Self?) -> String? {
        if node.isDirectory {
            switch suffix(name) {
            case "pvm", "hdd": return "Parallels"
            case "vmwarevm": return "VMware"
            case "utm": return "UTM"
            case "sparsebundle", "backupbundle": return "Sparse bundle"
            default: return nil
            }
        }
        switch name {
        case "data.img" where provider == .orb, "data.img.raw" where provider == .orb:
            return DiskProvider.orb.rawValue
        case "docker.raw", "docker.qcow2": return DiskProvider.docker.rawValue
        case "diffdisk", "basedisk":
            return provider == .colima || provider == .lima ? provider?.rawValue : nil
        default: break
        }
        switch suffix(name) {
        case "qcow", "qcow2": return provider?.rawValue ?? "QCOW disk"
        case "vdi": return "VirtualBox"
        case "vhd", "vhdx", "avhdx": return "Virtual hard disk"
        case "vmdk": return "VMDK disk"
        case "hds": return "Parallels"
        case "sparseimage": return "Sparse image"
        case "img" where node.logicalBytes != nil, "raw" where node.logicalBytes != nil: return "Disk image"
        default: return nil
        }
    }

    private static func suffix(_ name: String) -> Substring {
        guard let dot = name.lastIndex(of: ".") else { return "" }
        return name[name.index(after: dot)...]
    }
}
