#import "ADBShell.h"

static NSString * const kPartialSuffix = @".adbfinder-part";
// Longest file name ext4, f2fs and APFS accept, in UTF-8 bytes.
static const NSUInteger kMaxNameBytes = 255;

NSString *ADBShellQuote(NSString *value) {
    NSString *v = value ?: @"";
    v = [v stringByReplacingOccurrencesOfString:@"'" withString:@"'\\''"];
    return [NSString stringWithFormat:@"'%@'", v];
}

NSString *ADBShellRemoveCommand(NSArray<NSString *> *paths, NSArray<NSString *> *protectedPaths) {
    NSMutableString *command = [NSMutableString stringWithString:@"rm -rf --"];
    BOOL any = NO;
    for (NSString *path in paths) {
        if (!path.length || [path isEqualToString:@"/"] || [protectedPaths containsObject:path]) continue;
        [command appendFormat:@" %@", ADBShellQuote(path)];
        any = YES;
    }
    return any ? command : nil;
}

NSString *ADBShellRenameCommand(NSString *from, NSString *to) {
    return [NSString stringWithFormat:@"if [ -e %1$@ ]; then echo 'exists'; exit 1; fi; mv -- %2$@ %1$@",
            ADBShellQuote(to), ADBShellQuote(from)];
}

NSString *ADBShellCopyCommand(NSArray<NSString *> *sources, NSString *folder) {
    NSMutableString *command = [NSMutableString stringWithString:@"cp -R --"];
    for (NSString *path in sources) [command appendFormat:@" %@", ADBShellQuote(path)];
    // "./" keeps a relative folder that starts with a dash from reading as an option;
    // the trailing slash makes cp fail when the folder is missing instead of renaming into it.
    NSString *target = [folder hasPrefix:@"/"] ? folder : [@"./" stringByAppendingString:folder];
    if (![target hasSuffix:@"/"]) target = [target stringByAppendingString:@"/"];
    [command appendFormat:@" %@", ADBShellQuote(target)];
    return command;
}

NSString *ADBPartialPath(NSString *path) {
    NSRange slash = [path rangeOfString:@"/" options:NSBackwardsSearch];
    NSString *dir = slash.location == NSNotFound ? @"" : [path substringToIndex:slash.location + 1];
    NSString *name = slash.location == NSNotFound ? path : [path substringFromIndex:slash.location + 1];

    NSUInteger bytes = [name lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    if (bytes + kPartialSuffix.length <= kMaxNameBytes) {
        return [NSString stringWithFormat:@"%@%@%@", dir, name, kPartialSuffix];
    }
    // FNV-1a: stable across launches, so a retry reuses (and overwrites) the same partial file.
    uint32_t hash = 2166136261u;
    const char *utf8 = name.UTF8String;
    for (const unsigned char *p = (const unsigned char *)utf8; p && *p; p++) hash = (hash ^ *p) * 16777619u;
    return [NSString stringWithFormat:@"%@%@-%08x", dir, kPartialSuffix, hash];
}

NSString *ADBShellCommitUploadCommand(NSString *partial, NSString *remote) {
    return [NSString stringWithFormat:
            @"if [ -d %1$@ ]; then echo 'A folder with this name already exists.' >&2; exit 1; fi; mv -f -- %2$@ %1$@",
            ADBShellQuote(remote), ADBShellQuote(partial)];
}

NSString *ADBShellDiscardUploadCommand(NSString *partial) {
    return [NSString stringWithFormat:@"rm -f -- %@", ADBShellQuote(partial)];
}
