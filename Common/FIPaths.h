#ifndef FC_PATHS_H
#define FC_PATHS_H

#import <Foundation/Foundation.h>

#if (defined(FC_SCHEME_ROOTHIDE) || defined(THEOS_PACKAGE_SCHEME_ROOTHIDE)) && __has_include(<roothide.h>)
#import <roothide.h>
#define FC_IS_ROOTHIDE 1
static inline NSString *FCJBRootPath(NSString *path) {
    return jbroot(path);
}
static inline NSString *FCJailbreakSchemeName(void) {
    return @"RootHide";
}
#elif (defined(FC_SCHEME_ROOTLESS) || defined(THEOS_PACKAGE_SCHEME_ROOTLESS)) && __has_include(<rootless.h>)
#import <rootless.h>
#define FC_IS_ROOTLESS 1
static inline NSString *FCJBRootPath(NSString *path) {
    return ROOT_PATH_NS(path);
}
static inline NSString *FCJailbreakSchemeName(void) {
    return @"Rootless";
}
#else
static inline NSString *FCJBRootPath(NSString *path) {
#if defined(FC_SCHEME_ROOTLESS) || defined(THEOS_PACKAGE_SCHEME_ROOTLESS)
    if ([path hasPrefix:@"/var/jb"]) {
        return path;
    }
    return [@"/var/jb" stringByAppendingPathComponent:path];
#else
    return path;
#endif
}

static inline NSString *FCJailbreakSchemeName(void) {
#if defined(FC_SCHEME_ROOTHIDE) || defined(THEOS_PACKAGE_SCHEME_ROOTHIDE)
    return @"RootHide";
#elif defined(FC_SCHEME_ROOTLESS) || defined(THEOS_PACKAGE_SCHEME_ROOTLESS)
    return @"Rootless";
#else
    if ([[NSFileManager defaultManager] fileExistsAtPath:@"/var/jb"]) {
        return @"Rootless";
    }
    return @"Rootful / Standard";
#endif
}
#endif

#endif /* FC_PATHS_H */
