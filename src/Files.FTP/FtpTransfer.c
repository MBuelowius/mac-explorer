// Copyright (c) Files Community
// Licensed under the MIT License.

#include "FtpTransfer.h"
#include <curl/curl.h>
#include <pthread.h>

typedef struct {
    FtpWrite write;
    FtpProgress progress;
    void *context;
} Transfer;

static size_t receive(char *bytes, size_t size, size_t count, void *opaque) {
    Transfer *transfer = opaque;
    return transfer->write(bytes, size * count, transfer->context);
}

static int check_progress(void *opaque, curl_off_t total, curl_off_t downloaded,
                          curl_off_t upload_total, curl_off_t uploaded) {
    Transfer *transfer = opaque;
    return transfer->progress(transfer->context);
}

static CURLcode initialization;
static pthread_once_t initialize_once = PTHREAD_ONCE_INIT;

static void initialize(void) {
    initialization = curl_global_init(CURL_GLOBAL_DEFAULT);
}

FtpResult ftp_list(const char *url, const char *user, const char *password, bool requireTLS,
                   bool machineListing, FtpWrite write, FtpProgress progress, void *context) {
    pthread_once(&initialize_once, initialize);
    if (initialization != CURLE_OK) return FtpTransportFailed;
    CURL *curl = curl_easy_init();
    if (!curl) return FtpTransportFailed;

    Transfer transfer = {write, progress, context};
    CURLcode result = CURLE_OK;
    long response = 0;
#define SET(option, value) if ((result = curl_easy_setopt(curl, option, value)) != CURLE_OK) goto done
    SET(CURLOPT_URL, url);
    SET(CURLOPT_USERNAME, user);
    SET(CURLOPT_PASSWORD, password);
    SET(CURLOPT_PROXY, "");
    SET(CURLOPT_NOSIGNAL, 1L);
    SET(CURLOPT_CONNECTTIMEOUT_MS, 5000L);
    SET(CURLOPT_TIMEOUT_MS, 15000L);
    SET(CURLOPT_FTP_SKIP_PASV_IP, 1L);
    SET(CURLOPT_FTP_FILEMETHOD, CURLFTPMETHOD_SINGLECWD);
    SET(CURLOPT_PATH_AS_IS, 1L);
    SET(CURLOPT_USE_SSL, requireTLS ? CURLUSESSL_ALL : CURLUSESSL_NONE);
    SET(CURLOPT_WRITEFUNCTION, receive);
    SET(CURLOPT_WRITEDATA, &transfer);
    SET(CURLOPT_XFERINFOFUNCTION, check_progress);
    SET(CURLOPT_XFERINFODATA, &transfer);
    SET(CURLOPT_NOPROGRESS, 0L);
    if (machineListing) {
        SET(CURLOPT_CUSTOMREQUEST, "MLSD");
    }
#undef SET
    result = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response);
done:
    curl_easy_cleanup(curl);
    if (result == CURLE_OK) return FtpSuccess;
    if (result == CURLE_LOGIN_DENIED) return FtpAuthenticationRequired;
    if (result == CURLE_FTP_COULDNT_RETR_FILE && machineListing &&
        (response == 500 || response == 501 || response == 502 || response == 504)) {
        return FtpListingUnsupported;
    }
    if (response == 550) return FtpPathUnavailable;
    return FtpTransportFailed;
}
