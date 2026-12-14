// Dev probe (not shipped in the app): dlopen kalam-seg5.dylib and run
// Initialize -> FetchDeviceInfo -> FetchStorages -> Walk("/") -> Dispose
// against a connected MTP device. Each callback JSON is saved to
// /tmp/kalam_<step>.json. Note: the JSON includes the device serial number;
// treat those files as private.
//
//   ./Scripts/build-kalam.sh
//   cc -O2 -o /tmp/kalam-probe Scripts/kalam-probe.c
//   /tmp/kalam-probe Vendor/lib/arm64/kalam-seg5.dylib
//
// Verified 2026-12-14 on macOS 27.3 against a Nothing A069P (MTP mode):
// Initialize/FetchStorages/Walk("/")/Dispose all succeed, root listing
// returns the device's top-level folders.
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef void (*cb_t)(const char *);
typedef void (*fn0_t)(cb_t);
typedef void (*fn1_t)(const char *, cb_t);

static const char *g_step = "?";
static char g_last[1 << 20];

static void save_cb(const char *json) {
    if (!json) { printf("[%s] callback with NULL\n", g_step); return; }
    snprintf(g_last, sizeof(g_last), "%s", json);
    char path[256];
    snprintf(path, sizeof(path), "/tmp/kalam_%s.json", g_step);
    FILE *f = fopen(path, "w");
    if (f) { fputs(json, f); fclose(f); }
    printf("[%s] callback %zu bytes -> %s\n", g_step, strlen(json), path);
    // print first 600 chars for terminal visibility
    char preview[601];
    snprintf(preview, sizeof(preview), "%s", json);
    printf("  preview: %s%s\n", preview, strlen(json) > 600 ? "..." : "");
}

static void *must_sym(void *h, const char *name) {
    void *s = dlsym(h, name);
    if (!s) { fprintf(stderr, "missing symbol %s: %s\n", name, dlerror()); exit(2); }
    return s;
}

int main(int argc, char **argv) {
    if (argc < 2) { fprintf(stderr, "usage: %s <kalam-seg5.dylib>\n", argv[0]); return 1; }
    void *h = dlopen(argv[1], RTLD_NOW);
    if (!h) { fprintf(stderr, "dlopen failed: %s\n", dlerror()); return 1; }
    printf("dlopen OK\n");

    fn0_t Initialize = (fn0_t)must_sym(h, "Initialize");
    fn0_t FetchDeviceInfo = (fn0_t)must_sym(h, "FetchDeviceInfo");
    fn0_t FetchStorages = (fn0_t)must_sym(h, "FetchStorages");
    fn1_t Walk = (fn1_t)must_sym(h, "Walk");
    fn0_t Dispose = (fn0_t)must_sym(h, "Dispose");

    g_step = "initialize"; Initialize(save_cb);
    if (strstr(g_last, "\"error\":\"\"") == NULL && strstr(g_last, "\"error\": \"\"") == NULL) {
        printf("Initialize did not report empty error; full saved JSON in /tmp/kalam_initialize.json\n");
        // continue anyway; FetchStorages will clarify
    }
    g_step = "deviceinfo"; FetchDeviceInfo(save_cb);

    g_step = "storages"; FetchStorages(save_cb);
    const char *sid_ptr = strstr(g_last, "\"Sid\":");
    if (!sid_ptr) sid_ptr = strstr(g_last, "\"Sid\" :");
    long sid = sid_ptr ? strtol(sid_ptr + 6, NULL, 10) : 0;
    printf("parsed first Sid = %ld\n", sid);
    if (sid <= 0) { fprintf(stderr, "could not parse Sid; aborting before Walk\n"); return 3; }

    char walk_json[512];
    snprintf(walk_json, sizeof(walk_json),
             "{\"storageId\":%ld,\"fullPath\":\"/\",\"recursive\":false,\"skipDisallowedFiles\":false,\"skipHiddenFiles\":true}",
             sid);
    g_step = "walk_root";
    Walk(walk_json, save_cb);

    g_step = "dispose"; Dispose(save_cb);
    printf("PROBE_DONE\n");
    return 0;
}
