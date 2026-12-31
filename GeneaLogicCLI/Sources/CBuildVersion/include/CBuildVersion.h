#ifndef GENEALOGIC_BUILD_VERSION_H
#define GENEALOGIC_BUILD_VERSION_H

/// The version this build was stamped with by `scripts/version.sh`, as `genea --version`
/// prints it, or "development build". In C because a Swift target can't be handed a string
/// at build time; `Package.swift` defines it.
const char *_Nonnull genealogic_build_version(void);

#endif
