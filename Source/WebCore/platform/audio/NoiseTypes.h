// FIXME: (rdar://170854276) Swift cannot spell a C++ class template instantiation, so it names the fingerprinting noise and complex math std types through these aliases.
#pragma once
#include <complex>
#include <random>
namespace WebCore {
using NoiseEngine = std::mt19937;
using NoiseDistribution = std::normal_distribution<double>;
using ComplexFloat = std::complex<float>;
inline float complexAbs(ComplexFloat c) { return std::abs(c); }
inline float complexArg(ComplexFloat c) { return std::arg(c); }
inline ComplexFloat complexPolar(float r, float t) { return std::polar(r, t); }
}
