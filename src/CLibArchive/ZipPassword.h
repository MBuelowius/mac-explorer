// Password and disk APIs exported by macOS libarchive. See ZipReader.h.
#include <stddef.h>
#include <stdint.h>
#include <sys/stat.h>

struct archive;
struct archive_entry;

int archive_read_add_passphrase(struct archive *, const char *);
int archive_read_open_filename(struct archive *, const char *, size_t);
int archive_read_set_format_option(struct archive *, const char *, const char *, const char *);

struct archive *archive_read_disk_new(void);
int archive_read_disk_set_symlink_physical(struct archive *);
int archive_read_disk_entry_from_file(struct archive *, struct archive_entry *, int, const struct stat *);

struct archive *archive_write_new(void);
int archive_write_set_format_zip(struct archive *);
int archive_write_set_format_option(struct archive *, const char *, const char *, const char *);
int archive_write_set_passphrase(struct archive *, const char *);
int archive_write_open_filename(struct archive *, const char *);
ssize_t archive_write_data(struct archive *, const void *, size_t);
int archive_write_close(struct archive *);
int archive_write_free(struct archive *);

int archive_write_header(struct archive *, struct archive_entry *);
int archive_write_finish_entry(struct archive *);

struct archive_entry *archive_entry_new(void);
void archive_entry_free(struct archive_entry *);
void archive_entry_set_pathname(struct archive_entry *, const char *);
mode_t archive_entry_perm(struct archive_entry *);
const char *archive_entry_symlink(struct archive_entry *);
long archive_entry_mtime_nsec(struct archive_entry *);
