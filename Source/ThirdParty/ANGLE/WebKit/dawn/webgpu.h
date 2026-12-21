// WebGPU.framework installs this header.
// ANGLE's -IWebKit finds its own webgpu/webgpu.h
// for <WebGPU/WebGPU.h> on a case-insensitive volume,
// so continue the search after that directory.
#include_next <WebGPU/WebGPU.h>
