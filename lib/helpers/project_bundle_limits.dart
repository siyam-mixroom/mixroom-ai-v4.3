/// Shared transport/import limits. Backend storage limits are independent.
class ProjectBundleLimits {
  const ProjectBundleLimits._();
  static const compressedBytes = 512 * 1024 * 1024;
  static const extractedBytes = 1024 * 1024 * 1024;
  static const entries = 512;
}
