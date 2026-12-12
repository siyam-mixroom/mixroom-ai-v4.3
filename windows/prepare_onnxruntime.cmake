# Supply the plugin's system-library path with a reproducible, pinned SDK.
# Use the plugin's existing download path for other architectures and honor
# developers who explicitly configure an ONNX Runtime SDK.
if(NOT CMAKE_GENERATOR_PLATFORM STREQUAL "x64" OR
   (DEFINED USE_SYSTEM_ONNXRUNTIME AND NOT USE_SYSTEM_ONNXRUNTIME))
  return()
endif()

set(ort_release "onnxruntime-win-x64-1.22.0")
set(ort_cache "${CMAKE_BINARY_DIR}/mixroom-dependencies")
set(ort_archive "${ort_cache}/${ort_release}.zip")
set(ort_root "${ort_cache}/${ort_release}")
if((ONNXRUNTIME_ROOT_DIR AND NOT ONNXRUNTIME_ROOT_DIR STREQUAL ort_root) OR
   (ONNXRUNTIME_LIBRARY AND NOT ONNXRUNTIME_ROOT_DIR STREQUAL ort_root))
  return()
endif()
set(ort_sha256 "174c616efc0271194488642a72f1a514e01487da4dfe84c49296d66e40ebe0da")
file(MAKE_DIRECTORY "${ort_cache}")
set(ort_archive_hash "")
if(EXISTS "${ort_archive}")
  file(SHA256 "${ort_archive}" ort_archive_hash)
endif()
if(NOT ort_archive_hash STREQUAL ort_sha256)
  file(DOWNLOAD
    "https://github.com/microsoft/onnxruntime/releases/download/v1.22.0/${ort_release}.zip"
    "${ort_archive}.part"
    EXPECTED_HASH SHA256=${ort_sha256}
    TLS_VERIFY ON
    TIMEOUT 150)
  file(RENAME "${ort_archive}.part" "${ort_archive}")
endif()
if(NOT EXISTS "${ort_root}/lib/onnxruntime.dll" OR
   NOT EXISTS "${ort_root}/lib/onnxruntime_providers_shared.dll" OR
   NOT EXISTS "${ort_root}/include/onnxruntime_cxx_api.h" OR
   NOT EXISTS "${ort_root}/lib/onnxruntime.lib")
  execute_process(
    COMMAND "${CMAKE_COMMAND}" -E tar xf "${ort_archive}"
    WORKING_DIRECTORY "${ort_cache}"
    RESULT_VARIABLE ort_unpack)
  if(NOT ort_unpack EQUAL 0)
    message(FATAL_ERROR "Could not extract the verified pinned ONNX Runtime archive")
  endif()
endif()
set(ONNXRUNTIME_ROOT_DIR "${ort_root}" CACHE PATH "Mixroom's pinned ONNX Runtime SDK" FORCE)
set(ONNXRUNTIME_LIBRARY "${ort_root}/lib/onnxruntime.lib" CACHE FILEPATH "Pinned ONNX Runtime import library" FORCE)
set(ONNXRUNTIME_INCLUDE_DIR "${ort_root}/include" CACHE PATH "Pinned ONNX Runtime headers" FORCE)
set(MIXROOM_ONNXRUNTIME_RUNTIME_FILES
  "${ort_root}/lib/onnxruntime.dll"
  "${ort_root}/lib/onnxruntime_providers_shared.dll")
set(MIXROOM_ONNXRUNTIME_NOTICES
  "${ort_root}/LICENSE"
  "${ort_root}/ThirdPartyNotices.txt")
