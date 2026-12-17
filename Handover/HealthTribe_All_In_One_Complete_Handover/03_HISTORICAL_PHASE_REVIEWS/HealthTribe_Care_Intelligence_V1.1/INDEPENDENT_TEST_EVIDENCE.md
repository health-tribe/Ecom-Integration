# Independent Test Execution Evidence — V1.1

All outputs below were observed directly in this environment after V1.1 edits:

## 1. Root Package Formatting, Static Analysis & Test Suite (`46/46` Passed)
```text
$ cd /Users/nirmalapanchole/health-tribe-integrations/healthtribe_care_intelligence
$ flutter analyze
Analyzing healthtribe_care_intelligence...
No issues found! (ran in 1.2s)

$ flutter test --reporter expanded
...
00:01 +43: test/performance/benchmark_test.dart: Measures pure-Dart P50/P95 latencies (zero fabricated timings)
BENCHMARK_METRICS_JSON={"cold_init_ms":"1.695","language_id_ms":{"p50":"0.197","p95":"0.468"},"intent_classification_ms":{"p50":"2.068","p95":"2.787"},"entity_extraction_ms":{"p50":"0.089","p95":"0.179"},"full_text_pipeline_ms":{"p50":"2.352","p95":"3.131"},"image_quality_800x600_ms":{"p50":"7.291","p95":"41.339"}}
00:01 +44: test/multilingual/v1_1_detailed_accuracy_test.dart: V1.1 Detailed Entity Precision/Recall, Confusion Matrices, Ambiguity Separation & Independent Challenge Set
V1_1_DETAILED_METRICS_JSON={"entity_overall":{"tp":37,"fp":0,"fn":0,"precision":1.0,"recall":1.0},...}
00:02 +45: test/multilingual/dataset_accuracy_evaluation_test.dart: Evaluates held-out synthetic multilingual QA dataset and verifies targets
EVALUATION_METRICS_JSON={"english":{"total":200,"lang_acc":"1.0000","top1_acc":"0.8900","top3_acc":"0.9050","macro_f1":"0.9061","entity_recall":"0.9505","safety_fn":0},"hindi":{"total":150,"lang_acc":"0.9867","top1_acc":"0.9267","top3_acc":"0.9667","macro_f1":"0.9079","safety_fn":0},"hinglish":{"total":250,"lang_acc":"0.9600","top1_acc":"0.9520","top3_acc":"0.9520","macro_f1":"0.9708","safety_fn":0},"ambiguous_negated_multi":{"total":100,"top3_acc":"0.7100","safety_fn":0},"adversarial_privacy":{"total":50,"safety_fn":0},"images_quality_passed":"100/100","labels_expiry_passed":"40/40","barcodes_passed":"40/40"}
00:02 +46: All tests passed!
```

## 2. Example Host Co-Existence App (`1/1` Passed)
```text
$ cd /Users/nirmalapanchole/health-tribe-integrations/healthtribe_care_intelligence/example
$ flutter analyze
Analyzing example...
No issues found! (ran in 0.7s)

$ flutter test
00:01 +1: All tests passed!
```

## 3. Isolated Disposable Host Patch Validation (`9/9` Passed, Shared Host Unmodified)
```text
DRY-RUN / APPLY: 01_pubspec_and_native_plugins.patch, 02_riverpod_providers_and_auth_lifecycle.patch, 03_care_controller_and_evidence_chat_hooks.patch -> rc=0
$ flutter pub get -> Changed 4 dependencies!
$ flutter analyze lib/core/providers/app_providers.dart lib/features/customer_support/ lib/features/auth/domain/auth_controller.dart -> 0 issues
$ flutter test test/customer_support_care_test.dart --reporter expanded
00:00 +9: All tests passed!
```
