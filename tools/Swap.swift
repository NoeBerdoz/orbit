import Darwin

guard CommandLine.arguments.count == 3 else { exit(2) }
if renamex_np(CommandLine.arguments[1], CommandLine.arguments[2], UInt32(RENAME_SWAP)) != 0 {
    perror("Cannot exchange the two bundles")
    exit(1)
}
