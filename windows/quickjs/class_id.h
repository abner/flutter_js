#pragma once

#include <cstring>
#include <mutex>

#include "quickjs/quickjs.h"

// QuickJS allocates class IDs from an unsynchronized process-wide counter.
// Reuse DartObject's ID across isolates and runtime restarts. Other classes
// retain the bridge's original fresh ID per registration.
inline JSClassID AllocateClassId(const char* name) {
  static std::mutex mutex;
  static JSClassID dart_object_id = 0;
  JSClassID id = 0;
  std::lock_guard<std::mutex> lock(mutex);
  return JS_NewClassID(std::strcmp(name, "DartObject") == 0 ? &dart_object_id
                                                           : &id);
}
