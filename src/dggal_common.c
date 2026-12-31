#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#define HINSTANCE HINSTANCE_
#include <windows.h>
#undef HINSTANCE
#else
#include <unistd.h>
#endif

#include <dggal.h>
#include <string.h>
#include "duckdb_extension.h"

DUCKDB_EXTENSION_EXTERN

Application g_app = null;
Module g_mDGGAL = null;

#ifdef _WIN32
idx_t get_num_cpus(void) { SYSTEM_INFO si; GetSystemInfo(&si); return si.dwNumberOfProcessors > 0 ? si.dwNumberOfProcessors : 1; }
#else
idx_t get_num_cpus(void) { long n = sysconf(_SC_NPROCESSORS_ONLN); return n > 0 ? (idx_t)n : 1; }
#endif

void RegisterDggalFunctions(duckdb_connection connection);
void RegisterDggalHierarchyFunctions(duckdb_connection connection);
void RegisterDggalListFunctions(duckdb_connection connection);
void RegisterDggalGeomFunctions(duckdb_connection connection);
void RegisterDggalPatchTemplateFunction(duckdb_connection connection);

#include <stdatomic.h>

#define MAX_CACHED_DGGRS 32

static struct {
   char name[64];
   DGGRS instance;
   atomic_int ready;
} g_dggrs_cache[MAX_CACHED_DGGRS];
static atomic_int g_dggrs_count = 0;

DGGRS dggal_get_cached_dggrs(const char *name, idx_t len) {
   if (len == 0 || len >= 64) return null;

   int count = atomic_load_explicit(&g_dggrs_count, memory_order_acquire);
   if (count > MAX_CACHED_DGGRS) count = MAX_CACHED_DGGRS;

   for (int i = 0; i < count; i++) {
      if (atomic_load_explicit(&g_dggrs_cache[i].ready, memory_order_acquire) &&
          strncmp(g_dggrs_cache[i].name, name, len) == 0 &&
          g_dggrs_cache[i].name[len] == '\0') {
         return g_dggrs_cache[i].instance;
      }
   }

   char buf[64];
   memcpy(buf, name, len);
   buf[len] = '\0';

   Class *cls = eC_findClass(g_mDGGAL, buf);
   if (!cls || cls == CO(DGGRS) || !Class_isDerived(cls, CO(DGGRS))) return null;

   DGGRS inst = Instance_new(cls);
   if (inst) {
      int slot = atomic_fetch_add_explicit(&g_dggrs_count, 1, memory_order_relaxed);
      if (slot < MAX_CACHED_DGGRS) {
         memcpy(g_dggrs_cache[slot].name, buf, len + 1);
         g_dggrs_cache[slot].instance = inst;
         atomic_store_explicit(&g_dggrs_cache[slot].ready, 1, memory_order_release);
      }
   }
   return inst;
}


DGGRS dggal_resolve_chunk_dggrs(duckdb_function_info info, duckdb_data_chunk input, idx_t col_idx, idx_t count) {
   if (count == 0) return null;

   duckdb_vector vec = duckdb_data_chunk_get_vector(input, col_idx);
   uint64_t *valid = duckdb_vector_get_validity(vec);

   if (valid) {
      if (!duckdb_validity_row_is_valid(valid, 0)) {
         duckdb_scalar_function_set_error(info, "DGGRS argument cannot be NULL");
         return null;
      }
      for (idx_t i = 1; i < count; i++) {
         if (!duckdb_validity_row_is_valid(valid, i)) {
            duckdb_scalar_function_set_error(info, "DGGRS argument must be constant across rows");
            return null;
         }
      }
   }

   duckdb_string_t *v = (duckdb_string_t *)duckdb_vector_get_data(vec);
   uint64_t w0, w1;
   memcpy(&w0, (const char *)&v[0], 8);
   memcpy(&w1, (const char *)&v[0] + 8, 8);

   for (idx_t i = 1; i < count; i++) {
      uint64_t cw0, cw1;
      memcpy(&cw0, (const char *)&v[i], 8);
      memcpy(&cw1, (const char *)&v[i] + 8, 8);
      if (cw0 != w0 || cw1 != w1) {
         duckdb_scalar_function_set_error(info, "DGGRS argument must be constant across rows");
         return null;
      }
   }

   DGGRS d = dggal_get_cached_dggrs(duckdb_string_t_data(&v[0]), duckdb_string_t_length(v[0]));
   if (!d) {
      duckdb_scalar_function_set_error(info, "Unknown or unsupported DGGRS identifier");
   }
   return d;
}

void dggal_add_fn(duckdb_connection con, duckdb_scalar_function_set set, const char *name, duckdb_logical_type *params, idx_t n_params, duckdb_logical_type ret, duckdb_scalar_function_t cb) {
   duckdb_scalar_function fn = duckdb_create_scalar_function();
   duckdb_scalar_function_set_name(fn, name);
   for (idx_t i = 0; i < n_params; i++) {
      duckdb_scalar_function_add_parameter(fn, params[i]);
   }
   duckdb_scalar_function_set_return_type(fn, ret);
   duckdb_scalar_function_set_function(fn, cb);
   if (set) {
      duckdb_scalar_function_set_special_handling(fn);
      duckdb_add_scalar_function_to_set(set, fn);
   } else {
      duckdb_register_scalar_function(con, fn);
   }
   duckdb_destroy_scalar_function(&fn);
}

void dggal_reg_fn(duckdb_connection con, const char *name, duckdb_logical_type *params, idx_t n_params, duckdb_logical_type ret, duckdb_scalar_function_t cb) {
   dggal_add_fn(con, NULL, name, params, n_params, ret, cb);
}

void dggal_reg_fns(duckdb_connection con, const char *name, duckdb_logical_type **overloads, duckdb_logical_type ret, duckdb_scalar_function_t cb) {
   duckdb_scalar_function_set set = duckdb_create_scalar_function_set(name);
   for (idx_t k = 0; overloads[k]; k++) {
      idx_t n = 0;
      while (overloads[k][n]) n++;
      dggal_add_fn(NULL, set, name, overloads[k], n, ret, cb);
   }
   duckdb_register_scalar_function_set(con, set);
   duckdb_destroy_scalar_function_set(&set);
}

bool dggal_common_init(duckdb_connection connection) {
   if (!g_app) {
      // eC_setPoolingDisabled(true);
      g_app = ecrt_init(null, true, false, 0, null);
      g_mDGGAL = dggal_init(g_app);
   }
   if (!g_mDGGAL) return false;

   RegisterDggalFunctions(connection);
   RegisterDggalHierarchyFunctions(connection);
   RegisterDggalListFunctions(connection);
   RegisterDggalGeomFunctions(connection);
   RegisterDggalPatchTemplateFunction(connection);
   return true;
}
