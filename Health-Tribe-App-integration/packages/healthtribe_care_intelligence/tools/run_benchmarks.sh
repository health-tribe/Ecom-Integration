#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
flutter analyze
flutter test test/performance/benchmark_test.dart --reporter expanded
flutter test test/multilingual/dataset_accuracy_evaluation_test.dart --reporter expanded
