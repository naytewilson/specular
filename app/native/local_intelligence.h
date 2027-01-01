#ifndef SPECULAR_LOCAL_INTELLIGENCE_H
#define SPECULAR_LOCAL_INTELLIGENCE_H

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Runs strict ANE qualification gate and returns structured dictionary receipt.
// Never silently falls back to CPU/GPU; never uses NSTask.
NSDictionary *SpecularRunANEQualificationGate(void);

// JSON string wrapper around SpecularRunANEQualificationGate().
NSString *SpecularANEQualificationGateJSON(void);

// Predicts canonical Specular intent using the qualified LUT4 ANE model.
// Runs unsafe-pattern guard FIRST before any model execution.
NSString *SpecularPredictANEIntentJSON(NSString *prompt);

// Verifies CPUOnly vs MLComputeUnitsAll top-1 parity and held-out accuracy.
// If modelPath is nil or empty, uses SPECULAR_ANE_MODEL_PATH or bundled model.
NSString *SpecularVerifyANEParityJSON(NSString * _Nullable modelPath);

NS_ASSUME_NONNULL_END

#endif
