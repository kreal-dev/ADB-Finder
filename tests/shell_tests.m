// Tests for ADBFinder/ADBShell.m. Every command is run through a real /bin/sh in a
// scratch folder, so the checks are about what the shell does, not how the string looks.
//
//   ./tests/run.command

#import <Foundation/Foundation.h>
#import "../ADBFinder/ADBShell.h"

static int gFailures = 0;
static int gChecks = 0;

#define CHECK(cond, ...) do { \
    gChecks++; \
    if (!(cond)) { gFailures++; fprintf(stderr, "FAIL %s:%d  %s\n", __FILE__, __LINE__, [[NSString stringWithFormat:__VA_ARGS__] UTF8String]); } \
} while (0)

// Names a shell would mangle if the quoting were wrong.
static NSArray<NSString *> *NastyNames(void) {
    return @[
        @"plain.txt",
        @"with space.txt",
        @"  leading and trailing  ",
        @"it's.txt",
        @"''''",
        @"double\"quote.txt",
        @"$HOME.txt",
        @"$(touch pwned-subshell).txt",
        @"`touch pwned-backtick`.txt",
        @"semi;touch pwned-semicolon",
        @"amp & pipe | redirect > x",
        @"line\nbreak.txt",
        @"tab\there.txt",
        @"-rf",
        @"-n",
        @"--",
        @"*",
        @"back\\slash.txt",
        @"!bang #hash ~tilde",
        @"фото — копия.jpg",
    ];
}

static NSString *gDir;

static int Run(NSString *command, NSString **output) {
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:@"/bin/sh"];
    task.arguments = @[@"-c", command];
    task.currentDirectoryURL = [NSURL fileURLWithPath:gDir];
    NSPipe *pipe = [NSPipe pipe];
    task.standardOutput = pipe;
    task.standardError = pipe;
    [task launchAndReturnError:nil];
    NSData *data = [pipe.fileHandleForReading readDataToEndOfFile];
    [task waitUntilExit];
    if (output) *output = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    return task.terminationStatus;
}

static NSString *PathIn(NSString *name) { return [gDir stringByAppendingFormat:@"/%@", name]; }

static void Put(NSString *name, NSString *content) {
    [content writeToFile:PathIn(name) atomically:NO encoding:NSUTF8StringEncoding error:nil];
}

static NSString *Get(NSString *name) {
    return [NSString stringWithContentsOfFile:PathIn(name) encoding:NSUTF8StringEncoding error:nil];
}

static BOOL Exists(NSString *name) {
    return [NSFileManager.defaultManager fileExistsAtPath:PathIn(name)];
}

static void FreshDir(void) {
    NSFileManager *fm = NSFileManager.defaultManager;
    if (gDir) [fm removeItemAtPath:gDir error:nil];
    gDir = [NSTemporaryDirectory() stringByAppendingPathComponent:
            [@"adbfinder-tests-" stringByAppendingString:NSUUID.UUID.UUIDString]];
    [fm createDirectoryAtPath:gDir withIntermediateDirectories:YES attributes:nil error:nil];
}

// Nothing a name tried to smuggle in was executed.
static void CheckNotPwned(NSString *where) {
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:gDir error:nil]) {
        CHECK(![name hasPrefix:@"pwned"], @"%@: a name was executed as code, found “%@”", where, name);
    }
}

static void TestQuote(void) {
    FreshDir();
    for (NSString *name in NastyNames()) {
        NSString *out = nil;
        int status = Run([@"printf %s " stringByAppendingString:ADBShellQuote(name)], &out);
        CHECK(status == 0 && [out isEqualToString:name], @"quote round trip of “%@” gave “%@”", name, out);
    }
    NSString *out = nil;
    Run([@"printf %s " stringByAppendingString:ADBShellQuote(nil)], &out);
    CHECK([out isEqualToString:@""], @"nil quotes to an empty word");
    Run([NSString stringWithFormat:@"set -- %@ %@; echo $#", ADBShellQuote(@""), ADBShellQuote(@"a b")], &out);
    CHECK([out isEqualToString:@"2\n"], @"each quoted value is exactly one word, got %@", out);
    CheckNotPwned(@"quote");
}

static void TestRemove(void) {
    // Relative names (run inside the folder), so "-rf" and "*" really are bare words.
    FreshDir();
    for (NSString *name in NastyNames()) Put(name, @"x");
    Put(@"keep.txt", @"keep");
    Put(@"keep too.txt", @"keep");
    [NSFileManager.defaultManager createDirectoryAtPath:PathIn(@"dir with files/sub") withIntermediateDirectories:YES attributes:nil error:nil];
    Put(@"dir with files/sub/a.txt", @"x");

    NSMutableArray *victims = [NastyNames() mutableCopy];
    [victims removeObject:@"*"];   // deleted separately below: it must not act as a glob
    [victims addObject:@"dir with files"];
    NSString *out = nil;
    int status = Run(ADBShellRemoveCommand(victims, nil), &out);
    CHECK(status == 0, @"rm failed: %@", out);
    for (NSString *name in victims) CHECK(!Exists(name), @"“%@” survived rm", name);
    CHECK(Exists(@"*") && Exists(@"keep.txt") && Exists(@"keep too.txt"), @"rm took more than it was given");

    status = Run(ADBShellRemoveCommand(@[@"*"], nil), &out);
    CHECK(status == 0 && !Exists(@"*"), @"the file named * was not removed");
    CHECK(Exists(@"keep.txt") && Exists(@"keep too.txt"), @"* was expanded as a glob");
    CheckNotPwned(@"remove");

    // Absolute paths, as the app passes them.
    Put(@"abs it's $x.txt", @"x");
    Run(ADBShellRemoveCommand(@[PathIn(@"abs it's $x.txt")], nil), NULL);
    CHECK(!Exists(@"abs it's $x.txt"), @"absolute path not removed");

    // Protected and empty paths never reach the command.
    NSString *command = ADBShellRemoveCommand(@[@"/", @"/sdcard", @"", @"/sdcard/a"], @[@"/", @"/sdcard"]);
    CHECK([command isEqualToString:@"rm -rf -- '/sdcard/a'"], @"protected paths leaked: %@", command);
    CHECK(ADBShellRemoveCommand(@[@"/", @"/sdcard", @""], @[@"/sdcard"]) == nil, @"nothing to delete must give nil");
    CHECK(ADBShellRemoveCommand(@[], nil) == nil, @"empty list must give nil");
}

static void TestRename(void) {
    for (NSString *name in NastyNames()) {
        FreshDir();
        // "./" stands in for the absolute paths the app uses.
        NSString *from = [@"./" stringByAppendingString:name];
        Put(name, @"content");
        NSString *out = nil;
        int status = Run(ADBShellRenameCommand(from, @"./renamed 'target' $1"), &out);
        CHECK(status == 0 && !Exists(name) && [Get(@"renamed 'target' $1") isEqualToString:@"content"],
              @"rename from “%@” failed: %@", name, out);

        Put(@"source", @"new");
        status = Run(ADBShellRenameCommand(@"./source", from), &out);
        CHECK(status == 0 && [Get(name) isEqualToString:@"new"], @"rename to “%@” failed: %@", name, out);

        // Never overwrites.
        Put(@"other", @"other");
        status = Run(ADBShellRenameCommand(@"./other", from), &out);
        CHECK(status != 0 && [out hasPrefix:@"exists"], @"rename over “%@” must refuse, got %d %@", name, status, out);
        CHECK([Get(name) isEqualToString:@"new"] && [Get(@"other") isEqualToString:@"other"],
              @"refused rename over “%@” changed a file", name);
        CheckNotPwned(@"rename");
    }
    // Bare names with a leading dash.
    FreshDir();
    Put(@"-rf", @"dash");
    int status = Run(ADBShellRenameCommand(@"-rf", @"-n"), NULL);
    CHECK(status == 0 && [Get(@"-n") isEqualToString:@"dash"], @"rename of bare dash names failed");
}

static void TestCopy(void) {
    for (NSString *folder in @[@"target", @"target with 'quote' $HOME", @"-dash folder", @"line\nbreak"]) {
        FreshDir();
        NSFileManager *fm = NSFileManager.defaultManager;
        [fm createDirectoryAtPath:PathIn(folder) withIntermediateDirectories:YES attributes:nil error:nil];
        NSMutableArray *sources = [NSMutableArray array];
        for (NSString *name in NastyNames()) {
            Put(name, name);
            [sources addObject:name];
        }
        [fm createDirectoryAtPath:PathIn(@"some dir/inner") withIntermediateDirectories:YES attributes:nil error:nil];
        Put(@"some dir/inner/deep file.txt", @"deep");
        [sources addObject:@"some dir"];

        NSString *out = nil;
        int status = Run(ADBShellCopyCommand(sources, folder), &out);
        CHECK(status == 0, @"cp into “%@” failed: %@", folder, out);
        for (NSString *name in NastyNames()) {
            NSString *copied = [folder stringByAppendingFormat:@"/%@", name];
            CHECK([Get(copied) isEqualToString:name] && Exists(name), @"“%@” not copied into “%@”", name, folder);
        }
        CHECK([Get([folder stringByAppendingString:@"/some dir/inner/deep file.txt"]) isEqualToString:@"deep"],
              @"folder not copied recursively into “%@”", folder);
        CheckNotPwned(@"copy");
    }

    // Absolute folder, and a missing folder is an error rather than a rename.
    FreshDir();
    Put(@"a.txt", @"a");
    [NSFileManager.defaultManager createDirectoryAtPath:PathIn(@"abs dir") withIntermediateDirectories:YES attributes:nil error:nil];
    int status = Run(ADBShellCopyCommand(@[PathIn(@"a.txt")], PathIn(@"abs dir")), NULL);
    CHECK(status == 0 && [Get(@"abs dir/a.txt") isEqualToString:@"a"], @"cp with absolute paths failed");
    status = Run(ADBShellCopyCommand(@[PathIn(@"a.txt")], PathIn(@"missing")), NULL);
    CHECK(status != 0 && !Exists(@"missing"), @"cp into a missing folder must fail, not create a file");
}

static void TestPartialPath(void) {
    CHECK([ADBPartialPath(@"/sdcard/DCIM/photo.jpg") isEqualToString:@"/sdcard/DCIM/photo.jpg.adbfinder-part"], @"plain partial path");
    CHECK([ADBPartialPath(@"/photo.jpg") isEqualToString:@"/photo.jpg.adbfinder-part"], @"partial path in the root");
    CHECK([ADBPartialPath(@"photo.jpg") isEqualToString:@"photo.jpg.adbfinder-part"], @"partial path without a folder");
    CHECK([ADBPartialPath(@"/a.b/c") isEqualToString:@"/a.b/c.adbfinder-part"], @"dots in the folder are left alone");

    // The longest names a phone accepts: the partial name must still fit in 255 bytes
    // and stay in the same folder.
    NSString *ascii = [@"" stringByPaddingToLength:255 withString:@"a" startingAtIndex:0];
    NSString *cyrillic = [@"" stringByPaddingToLength:127 withString:@"я" startingAtIndex:0];
    NSString *edge = [@"" stringByPaddingToLength:240 withString:@"b" startingAtIndex:0];
    for (NSString *name in @[ascii, cyrillic, edge]) {
        NSString *path = [@"/sdcard/Download/" stringByAppendingString:name];
        NSString *partial = ADBPartialPath(path);
        NSString *partialName = partial.lastPathComponent;
        CHECK([partialName lengthOfBytesUsingEncoding:NSUTF8StringEncoding] <= 255, @"partial name too long: %@", partialName);
        CHECK([partial hasPrefix:@"/sdcard/Download/"] && ![partialName containsString:@"/"], @"partial left its folder: %@", partial);
        CHECK(![partial isEqualToString:path], @"partial equals the target");
        CHECK([partial isEqualToString:ADBPartialPath(path)], @"partial name must be stable for retries");
    }
    CHECK([ADBPartialPath([@"/d/" stringByAppendingString:edge]) hasSuffix:@".adbfinder-part"], @"240-byte name still takes the plain suffix");
    CHECK(![ADBPartialPath([@"/d/" stringByAppendingString:ascii]) isEqualToString:
            ADBPartialPath([@"/d/" stringByAppendingString:[ascii stringByReplacingCharactersInRange:NSMakeRange(0, 1) withString:@"z"]])],
          @"different long names must not share a partial file");
}

// The bug this module was written for: replacing a file and stopping half-way.
static void TestUpload(void) {
    for (NSString *name in NastyNames()) {
        FreshDir();
        NSString *remote = PathIn(name);
        NSString *partial = ADBPartialPath(remote);
        NSString *partialName = partial.lastPathComponent;

        // Stopped while replacing: the original is untouched, the partial is gone.
        Put(name, @"original");
        Put(partialName, @"half of the new fi");
        NSString *out = nil;
        int status = Run(ADBShellDiscardUploadCommand(partial), &out);
        CHECK(status == 0 && !Exists(partialName), @"discard left the partial of “%@”: %@", name, out);
        CHECK([Get(name) isEqualToString:@"original"], @"discard damaged the original “%@”", name);
        CHECK(Run(ADBShellDiscardUploadCommand(partial), NULL) == 0, @"discard with nothing to remove must succeed");

        // Finished: the new content replaces the original, nothing is left over.
        Put(partialName, @"the whole new file");
        status = Run(ADBShellCommitUploadCommand(partial, remote), &out);
        CHECK(status == 0 && !Exists(partialName) && [Get(name) isEqualToString:@"the whole new file"],
              @"commit over “%@” failed: %@", name, out);

        // First upload, nothing to replace.
        [NSFileManager.defaultManager removeItemAtPath:remote error:nil];
        Put(partialName, @"first");
        status = Run(ADBShellCommitUploadCommand(partial, remote), &out);
        CHECK(status == 0 && [Get(name) isEqualToString:@"first"], @"first commit of “%@” failed: %@", name, out);
        CheckNotPwned(@"upload");
    }

    // A folder with the target's name: refuse, keep the folder and its contents.
    FreshDir();
    [NSFileManager.defaultManager createDirectoryAtPath:PathIn(@"Album") withIntermediateDirectories:YES attributes:nil error:nil];
    Put(@"Album/inside.txt", @"inside");
    NSString *partial = ADBPartialPath(PathIn(@"Album"));
    Put(partial.lastPathComponent, @"new");
    NSString *out = nil;
    int status = Run(ADBShellCommitUploadCommand(partial, PathIn(@"Album")), &out);
    CHECK(status != 0 && out.length, @"commit over a folder must fail with a message");
    CHECK([Get(@"Album/inside.txt") isEqualToString:@"inside"], @"commit over a folder damaged it");
    CHECK([[NSFileManager.defaultManager contentsOfDirectoryAtPath:PathIn(@"Album") error:nil] count] == 1,
          @"the partial file ended up inside the folder");
}

int main(void) {
    @autoreleasepool {
        TestQuote();
        TestRemove();
        TestRename();
        TestCopy();
        TestPartialPath();
        TestUpload();
        if (gDir) [NSFileManager.defaultManager removeItemAtPath:gDir error:nil];
        if (gFailures) {
            fprintf(stderr, "%d of %d checks failed\n", gFailures, gChecks);
            return 1;
        }
        printf("OK: %d checks passed\n", gChecks);
    }
    return 0;
}
