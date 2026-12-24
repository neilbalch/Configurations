/*
 * Publish Intel RAPL package power as a 1-second average.
 *
 * energy_uj is root-only because the raw counter is a power side channel.
 * This process reads it, converts the difference to watts, and writes only
 * that average where System Monitor's unprivileged plugin can read it.
 */

#define _GNU_SOURCE

#include <ctype.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

static const double kMinIntervalSec = 0.2;
static const double kMaxIntervalSec = 5.0;
static const double kMaxWatts = 2000.0;
static const char kPowercapDir[] = "/sys/class/powercap";

static int read_file(const char *path, char *buf, size_t buflen)
{
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    ssize_t n;
    if (fd < 0) {
        return -1;
    }
    n = read(fd, buf, buflen - 1);
    close(fd);
    if (n <= 0) {
        return -1;
    }
    buf[n] = '\0';
    while (n > 0 && (buf[n - 1] == '\n' || buf[n - 1] == '\r')) {
        buf[--n] = '\0';
    }
    return 0;
}

static int read_u64(const char *path, unsigned long long *out)
{
    char buf[64];
    char *end = NULL;
    if (read_file(path, buf, sizeof buf) != 0) {
        return -1;
    }
    errno = 0;
    *out = strtoull(buf, &end, 10);
    if (errno != 0 || end == buf) {
        return -1;
    }
    return 0;
}

/* intel-rapl:0 is a package. intel-rapl:0:0 is a subdomain such as core. */
static int is_package_entry(const char *name)
{
    const char *suffix;
    if (strncmp(name, "intel-rapl:", 11) != 0) {
        return 0;
    }
    suffix = name + 11;
    if (*suffix == '\0') {
        return 0;
    }
    for (const char *p = suffix; *p != '\0'; ++p) {
        if (!isdigit((unsigned char)*p)) {
            return 0;
        }
    }
    return 1;
}

static int find_package(char *domain, size_t domain_len)
{
    DIR *dir = opendir(kPowercapDir);
    char chosen[NAME_MAX + 1];
    int found = 0;
    if (dir == NULL) {
        return -1;
    }
    chosen[0] = '\0';
    for (;;) {
        char name_path[PATH_MAX];
        char name[64];
        struct dirent *ent = readdir(dir);
        if (ent == NULL) {
            break;
        }
        if (!is_package_entry(ent->d_name)) {
            continue;
        }
        if (snprintf(name_path, sizeof name_path, "%s/%s/name", kPowercapDir, ent->d_name) >= (int)sizeof name_path) {
            continue;
        }
        if (read_file(name_path, name, sizeof name) != 0) {
            continue;
        }
        if (strncmp(name, "package-", 8) != 0) {
            continue;
        }
        if (!found || strcmp(name, "package-0") == 0) {
            snprintf(chosen, sizeof chosen, "%s", ent->d_name);
            found = 1;
            if (strcmp(name, "package-0") == 0) {
                break;
            }
        }
    }
    closedir(dir);
    if (!found) {
        return -1;
    }
    if (snprintf(domain, domain_len, "%s/%s", kPowercapDir, chosen) >= (int)domain_len) {
        return -1;
    }
    return 0;
}

static double seconds_between(const struct timespec *prev, const struct timespec *cur)
{
    return (double)(cur->tv_sec - prev->tv_sec) + (double)(cur->tv_nsec - prev->tv_nsec) / 1e9;
}

static int publish(const char *tmp_path, const char *out_path, double watts)
{
    int fd = open(tmp_path, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
    FILE *file;
    if (fd < 0) {
        return -1;
    }
    file = fdopen(fd, "w");
    if (file == NULL) {
        close(fd);
        return -1;
    }
    if (fprintf(file, "%.2f\n", watts) < 0 || fflush(file) != 0 || fsync(fileno(file)) != 0) {
        fclose(file);
        return -1;
    }
    if (fclose(file) != 0) {
        return -1;
    }
    if (rename(tmp_path, out_path) != 0) {
        return -1;
    }
    return 0;
}

int main(void)
{
    char domain[PATH_MAX];
    char energy_path[PATH_MAX];
    char range_path[PATH_MAX];
    char out_path[PATH_MAX];
    char tmp_path[PATH_MAX];
    const char *runtime_dir;
    unsigned long long max_range = 0;
    unsigned long long prev_energy = 0;
    struct timespec prev_time;
    int logged_wait = 0;
    int have_prev = 0;

    runtime_dir = getenv("RUNTIME_DIRECTORY");
    if (runtime_dir == NULL || runtime_dir[0] == '\0') {
        runtime_dir = "/run/cpu-package-power";
    }
    if (snprintf(out_path, sizeof out_path, "%s/package_watts", runtime_dir) >= (int)sizeof out_path
        || snprintf(tmp_path, sizeof tmp_path, "%s/package_watts.tmp", runtime_dir) >= (int)sizeof tmp_path) {
        fprintf(stderr, "cpu-package-powerd: runtime path is too long\n");
        return 1;
    }

    umask(022);

    for (;;) {
        if (find_package(domain, sizeof domain) == 0) {
            break;
        }
        if (!logged_wait) {
            fprintf(stderr, "cpu-package-powerd: waiting for an Intel RAPL package domain: %s\n", strerror(errno));
            logged_wait = 1;
        }
        sleep(2);
    }

    if (snprintf(energy_path, sizeof energy_path, "%s/energy_uj", domain) >= (int)sizeof energy_path
        || snprintf(range_path, sizeof range_path, "%s/max_energy_range_uj", domain) >= (int)sizeof range_path) {
        fprintf(stderr, "cpu-package-powerd: sysfs path is too long\n");
        return 1;
    }
    if (read_u64(range_path, &max_range) != 0) {
        fprintf(stderr, "cpu-package-powerd: cannot read %s: %s\n", range_path, strerror(errno));
        max_range = 0;
    }
    fprintf(stderr, "cpu-package-powerd: reading %s, publishing %s\n", energy_path, out_path);

    for (;;) {
        unsigned long long energy = 0;
        struct timespec now;
        const struct timespec sleep_for = {.tv_sec = 1, .tv_nsec = 0};

        clock_nanosleep(CLOCK_MONOTONIC, 0, &sleep_for, NULL);

        if (read_u64(energy_path, &energy) != 0 || clock_gettime(CLOCK_MONOTONIC, &now) != 0) {
            fprintf(stderr, "cpu-package-powerd: read failed: %s\n", strerror(errno));
            have_prev = 0;
            continue;
        }
        if (!have_prev) {
            prev_energy = energy;
            prev_time = now;
            have_prev = 1;
            continue;
        }

        {
            unsigned long long delta;
            double dt = seconds_between(&prev_time, &now);
            double watts;
            if (energy >= prev_energy) {
                delta = energy - prev_energy;
            } else if (max_range > prev_energy) {
                delta = (max_range - prev_energy) + energy;
            } else {
                prev_energy = energy;
                prev_time = now;
                continue;
            }
            prev_energy = energy;
            prev_time = now;

            if (dt < kMinIntervalSec || dt > kMaxIntervalSec) {
                continue;
            }
            watts = ((double)delta / 1e6) / dt;
            if (!(watts >= 0.0) || watts > kMaxWatts) {
                fprintf(stderr, "cpu-package-powerd: ignored implausible sample %.2f W\n", watts);
                continue;
            }
            if (publish(tmp_path, out_path, watts) != 0) {
                fprintf(stderr, "cpu-package-powerd: cannot publish %s: %s\n", out_path, strerror(errno));
            }
        }
    }
}
