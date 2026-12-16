/*
 * NixOS compatibility shim for Magnitude's desktop-host.node native addon.
 *
 * Upstream desktop-host.node checks a root-owned lock file at
 * /var/lib/magnitude-desktop/installation.lock created by apt/dnf/pacman
 * maintainer scripts to guard against in-place package upgrades. On NixOS the
 * package lives immutably in /nix/store, so that lock file does not exist.
 *
 * This shim loads desktop-host.real.node from the same directory, forwards all
 * of its real exports (ownership locks, parent lifetime guard, memory sampling,
 * process replacement, etc.), and replaces the three Linux installation-lease
 * helpers with no-ops.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <dlfcn.h>
#include <limits.h>
#include <node_api.h>
#include <stdio.h>
#include <string.h>

typedef napi_value (*napi_register_fn)(napi_env env, napi_value exports);

static napi_value noop_undefined(napi_env env, napi_callback_info info) {
  (void)info;
  napi_value result = NULL;
  napi_get_undefined(env, &result);
  return result;
}

static napi_value noop_lease(napi_env env, napi_callback_info info) {
  (void)info;
  napi_value result = NULL;
  napi_create_object(env, &result);
  return result;
}

static int is_overridden_lease_key(const char *name) {
  return strcmp(name, "adoptInstallationLease") == 0 ||
         strcmp(name, "acquireInstallationLease") == 0 ||
         strcmp(name, "releaseInstallationLease") == 0;
}

static napi_value init(napi_env env, napi_value exports) {
  Dl_info dl_info;
  if (!dladdr((const void *)init, &dl_info) || !dl_info.dli_fname) {
    napi_throw_error(env, NULL, "Cannot resolve desktop-host.node path");
    return NULL;
  }

  const char *slash = strrchr(dl_info.dli_fname, '/');
  if (!slash) {
    napi_throw_error(env, NULL, "Cannot resolve desktop-host.node directory");
    return NULL;
  }

  size_t dir_len = (size_t)(slash - dl_info.dli_fname);
  char real_path[PATH_MAX];
  int written = snprintf(real_path, sizeof(real_path), "%.*s/desktop-host.real.node",
                         (int)dir_len, dl_info.dli_fname);
  if (written < 0 || (size_t)written >= sizeof(real_path)) {
    napi_throw_error(env, NULL, "desktop-host.real.node path too long");
    return NULL;
  }

  void *handle = dlopen(real_path, RTLD_NOW | RTLD_LOCAL);
  if (!handle) {
    const char *err = dlerror();
    napi_throw_error(env, NULL, err ? err : "Failed to load desktop-host.real.node");
    return NULL;
  }

  napi_register_fn real_init = NULL;
  *(void **)(&real_init) = dlsym(handle, "napi_register_module_v1");
  if (!real_init) {
    napi_throw_error(env, NULL, "desktop-host.real.node missing napi_register_module_v1");
    return NULL;
  }

  napi_value raw_exports = NULL;
  if (napi_create_object(env, &raw_exports) != napi_ok) {
    return NULL;
  }

  napi_value real_exports = real_init(env, raw_exports);
  if (!real_exports) {
    return NULL;
  }

  napi_value keys = NULL;
  if (napi_get_all_property_names(
          env, real_exports, napi_key_own_only, napi_key_all_properties,
          napi_key_numbers_to_strings, &keys) != napi_ok) {
    return NULL;
  }

  uint32_t length = 0;
  if (napi_get_array_length(env, keys, &length) != napi_ok) {
    return NULL;
  }

  for (uint32_t i = 0; i < length; i++) {
    napi_value key = NULL;
    if (napi_get_element(env, keys, i, &key) != napi_ok) {
      return NULL;
    }

    char key_buf[256];
    size_t key_len = 0;
    if (napi_get_value_string_utf8(env, key, key_buf, sizeof(key_buf), &key_len) == napi_ok &&
        is_overridden_lease_key(key_buf)) {
      continue;
    }

    napi_value val = NULL;
    if (napi_get_property(env, real_exports, key, &val) != napi_ok) {
      return NULL;
    }
    if (napi_set_property(env, exports, key, val) != napi_ok) {
      return NULL;
    }
  }

  napi_property_descriptor overrides[] = {
    {"adoptInstallationLease", NULL, noop_undefined, NULL, NULL, NULL, napi_default, NULL},
    {"acquireInstallationLease", NULL, noop_lease, NULL, NULL, NULL, napi_default, NULL},
    {"releaseInstallationLease", NULL, noop_undefined, NULL, NULL, NULL, napi_default, NULL},
  };
  if (napi_define_properties(
          env, exports, sizeof(overrides) / sizeof(overrides[0]), overrides) != napi_ok) {
    return NULL;
  }

  return exports;
}

NAPI_MODULE_INIT() {
  return init(env, exports);
}
