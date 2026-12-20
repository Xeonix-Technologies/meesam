/**
 * The vault's bucket client. The S3 code itself is shared with the worker and lives in @meesam/db
 * (object-store); this file adds what only the vault needs: the file name rule and the upload limits.
 */
export { vaultConfig, putObject, getObject, deleteObject, copyObject, presignGet, type VaultConfig } from "@meesam/db";

/**
 * Vault key per item 43: regno_serial_DDMMYY_TYPE.ext — an empty part stays empty. For a registry that keeps one number
 * from filing to registration (`rules.numbers.one_number`, the UAE) the number is written once, number_DDMMYY_TYPE.ext, so
 * that the name does not begin with "_" (Founder ruling 20 Dec 2026: "Change it now"); files named before keep their names.
 */
export function vaultKey(registrationNo: string | null | undefined, applicationNo: string | null | undefined, date: Date, docType: string, ext: string, oneNumber = false): string {
  const clean = (s: string | null | undefined) => (s ?? "").replace(/[^A-Za-z0-9-]/g, "");
  const dd = String(date.getUTCDate()).padStart(2, "0");
  const mm = String(date.getUTCMonth() + 1).padStart(2, "0");
  const yy = String(date.getUTCFullYear()).slice(-2);
  const numbers = oneNumber ? clean(applicationNo) || clean(registrationNo) : `${clean(registrationNo)}_${clean(applicationNo)}`;
  return `${numbers}_${dd}${mm}${yy}_${docType.toUpperCase()}.${ext.toLowerCase().replace(/[^a-z0-9]/g, "")}`;
}

export const ALLOWED_UPLOAD_TYPES: Record<string, string> = {
  "application/pdf": "pdf",
  "image/png": "png",
  "image/jpeg": "jpg",
  "image/webp": "webp",
  "image/tiff": "tif",
};
export const MAX_UPLOAD_BYTES = 25 * 1024 * 1024;
