#!/bin/bash

# 프로젝트 루트 기준 소스 폴더 및 출력 파일 경로 설정
PROJECT_DIR="/Users/admin/Documents/xcodeProjects/KiwoomDayTrader"
SOURCE_DIR="$PROJECT_DIR/KiwoomDayTrader"
OUTPUT_FILE="$HOME/Desktop/KiwoomDayTrader_AllSources.txt"

cd "$PROJECT_DIR" || exit 1

# 기존 병합 파일 초기화
: > "$OUTPUT_FILE"

FILE_COUNT=0

# 알파벳 순으로 정렬된 모든 .swift 파일을 순회하며 구분선과 함께 병합
while IFS= read -r filepath; do
    echo "===== FILE: $filepath =====" >> "$OUTPUT_FILE"
    cat "$filepath" >> "$OUTPUT_FILE"
    echo "" >> "$OUTPUT_FILE"
    FILE_COUNT=$((FILE_COUNT + 1))
done < <(find "KiwoomDayTrader" -name "*.swift" | sort)

echo "✅ 병합 완료: 총 ${FILE_COUNT}개 .swift 파일 -> $OUTPUT_FILE"
