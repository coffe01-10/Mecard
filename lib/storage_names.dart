/// 应用本地写入与读取使用的文件名和格式。
const databaseFileName = 'mecard.sqlite';
const backupEntryName = 'mecard.json';
const recoveryBackupFileName = 'mecard_recovery_before_restore.zip';
const deckPackageFormat = 'mecard-deck';
const webDatabaseName = 'mecard';
const defaultProfileId = 'default';

bool isDefaultProfile(String? profileId) =>
    profileId == null || profileId.isEmpty || profileId == defaultProfileId;

String profileDatabaseFileName(String? profileId) => isDefaultProfile(profileId)
    ? databaseFileName
    : 'mecard_profile_$profileId.sqlite';

String profileRecoveryFileName(String? profileId) => isDefaultProfile(profileId)
    ? recoveryBackupFileName
    : 'mecard_profile_${profileId}_recovery_before_restore.zip';

const appVersion = '1.0.24';
const appDisplayVersion = '1.24';
const appBuild = '25';
