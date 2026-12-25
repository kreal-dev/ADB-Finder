// Shell commands that run on the phone (`adb shell <command>`), built from paths.
// No UI and no adb here: plain strings in, plain strings out, so tests can run
// the result through a real shell.

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// One shell word that expands to exactly `value`, whatever it contains
// (spaces, quotes, $, backticks, newlines, a leading dash).
NSString *ADBShellQuote(NSString * _Nullable value);

// `rm -rf -- …` for `paths`. Empty paths and anything listed in `protectedPaths`
// (storage roots) are left out; nil when nothing is left to delete.
NSString * _Nullable ADBShellRemoveCommand(NSArray<NSString *> *paths, NSArray<NSString *> * _Nullable protectedPaths);

// Renames `from` to `to`; prints "exists" and fails instead of overwriting.
NSString *ADBShellRenameCommand(NSString *from, NSString *to);

// `cp -R -- sources… folder/`.
NSString *ADBShellCopyCommand(NSArray<NSString *> *sources, NSString *folder);

// Where a transfer writes until it is complete: "<path>.adbfinder-part", next to
// the final file (same filesystem, so the rename is atomic). Names too long for
// the suffix get a short hashed name in the same folder instead.
NSString *ADBPartialPath(NSString *path);

// Moves a finished upload from `partial` over `remote`. Refuses when `remote`
// is a folder, so the file never lands inside it under the temporary name.
NSString *ADBShellCommitUploadCommand(NSString *partial, NSString *remote);

// Removes an unfinished upload. Only ever given the partial path.
NSString *ADBShellDiscardUploadCommand(NSString *partial);

NS_ASSUME_NONNULL_END
