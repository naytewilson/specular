#ifndef SPECULAR_FORGE_DOCS_NATIVE_H
#define SPECULAR_FORGE_DOCS_NATIVE_H

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

#ifdef __cplusplus
extern "C" {
#endif

// Multi-file PDF merge into outPath (refuses silent overwrite unless overwrite=YES).
NSDictionary *SpecularDocsMergePDFs(NSArray<NSString *> *inPaths,
                                    NSString *outPath,
                                    BOOL overwrite);

// Page-range PDF split (1-indexed inclusive [startPage, endPage]).
NSDictionary *SpecularDocsSplitPDF(NSString *inPath,
                                   NSString *outPath,
                                   NSInteger startPage,
                                   NSInteger endPage,
                                   BOOL overwrite);

// Standalone Vision OCR text + per-page JSON export for a PDF.
NSDictionary *SpecularDocsOCRPDFToJSON(NSString *inPath, NSInteger maxPages);

// Add highlight or note annotation to a 1-indexed PDF page.
NSDictionary *SpecularDocsAnnotatePDF(NSString *inPath,
                                      NSString *outPath,
                                      NSInteger pageIndex1,
                                      NSString *kind, // "highlight" or "note"
                                      NSString *text,
                                      CGRect rect,
                                      BOOL overwrite);

// OS-audited CommonCrypto SHA-256 and SHA-512 checksums for a file.
NSDictionary *SpecularDocsChecksumFile(NSString *inPath);

// Strict Unicode NFC/NFD normalization equality helper for duplicate-name checks.
BOOL SpecularDocsPathsCollideUnicode(NSString *a, NSString *b);

// Extract text + bounding boxes from PDF (PDFKit + 300-DPI Vision OCR merge),
// detect PII categories (email, phone, ssn, ipv4, coord, api_key, card), and
// return JSON with masked redacted_preview strings (never leaking raw secrets).
NSString *SpecularDocsRedactSpansJSON(NSString *inPath);

// Selective rasterized black-box PDF redaction with post-burn 300-DPI Vision
// OCR verification. Fails closed if input is missing/corrupt/locked or if any
// selected span's text remains readable after redaction.
NSString *SpecularDocsRedactSelectiveJSON(NSString *inPath,
                                          NSString *outPath,
                                          NSString * _Nullable onlySpansCSV,
                                          NSString * _Nullable excludeSpansCSV);

// Worker dispatch entrypoint for document sub-operations.
NSString *SpecularDocsDispatchWorkerJSON(NSString *subOp, NSString *argsJson, BOOL * _Nullable okOut);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END

#endif // SPECULAR_FORGE_DOCS_NATIVE_H
