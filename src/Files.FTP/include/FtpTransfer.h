// Copyright (c) Files Community
// Licensed under the MIT License.

#include <stdbool.h>
#include <stddef.h>

typedef size_t (*FtpWrite)(const char *bytes, size_t count, void *context);
typedef int (*FtpProgress)(void *context);

typedef enum {
    FtpSuccess,
    FtpAuthenticationRequired,
    FtpListingUnsupported,
    FtpPathUnavailable,
    FtpTransportFailed
} FtpResult;

FtpResult ftp_list(const char *url, const char *user, const char *password, bool requireTLS,
                   bool machineListing, FtpWrite write, FtpProgress progress, void *context);
