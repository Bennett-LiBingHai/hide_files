/// Shared constants for the vault file formats and cryptography.
abstract final class VaultConstants {
  static const String appName = 'Hide Files';
  static const String vaultFormat = 'hidefiles-vault';
  static const int formatVersion = 1;

  static const String keyWrapAadPrefix = 'hidefiles-keywrap-v1|';
  static const String indexAadPrefix = 'hidefiles-index-v1|';
  static const String blobAadPrefix = 'hidefiles-blob-v1|';

  static const int nonceLength = 12;
  static const int tagLength = 16;
  static const int masterKeyLength = 32;
  static const int saltLength = 16;
  static const int idLengthBytes = 16;

  static const int chunkSize = 1024 * 1024;
  static const int padTo = 64 * 1024;
  static const int maxChunkSize = 64 * 1024 * 1024;

  static const String rootFolderId = 'f_root';

  static const int argon2MemoryKiB = 64 * 1024;
  static const int argon2Iterations = 3;
  static const int argon2Parallelism = 1;
  static const int argon2HashLength = 32;

  static const int minPasswordLength = 8;
  static const int defaultAutoLockMinutes = 5;
}
