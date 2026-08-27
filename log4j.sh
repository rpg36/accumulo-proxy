#!/usr/bin/env bash
#
# Licensed to the Apache Software Foundation (ASF) under one
# or more contributor license agreements.  See the NOTICE file
# distributed with this work for additional information
# regarding copyright ownership.  The ASF licenses this file
# to you under the Apache License, Version 2.0 (the
# "License"); you may not use this file except in compliance
# with the License.  You may obtain a copy of the License at
#
#   https://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing,
# software distributed under the License is distributed on an
# "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY
# KIND, either express or implied.  See the License for the
# specific language governing permissions and limitations
# under the License.
#


set -euo pipefail

# ---------------------------------------------------------------------------
# Replace Apache Log4j 2 artifacts inside all .tar.gz archives in ./resources.
#
# Usage:
#
#   ./replace-log4j.sh 2.25.5
#
# Optional:
#
#   RESOURCE_DIR=/some/path ./replace-log4j.sh 2.25.5
#
# Original archives are retained as:
#
#   archive-name.tar.gz.original
#
# Downloaded Log4j artifacts are cached under:
#
#   ./resources/.log4j-cache/<version>
#
# Requirements:
#
#   bash, curl, find, grep, sed, awk, tar, unzip
# ---------------------------------------------------------------------------

if [[ $# -ne 1 ]]; then
    echo "Usage: $0 <log4j-version>" >&2
    echo "Example: $0 2.25.5" >&2
    exit 2
fi

LOG4J_VERSION="$1"

RESOURCE_DIR="${RESOURCE_DIR:-./resources}"
MAVEN_CENTRAL="${MAVEN_CENTRAL:-https://repo.maven.apache.org/maven2}"

LOG4J_GROUP_ID="org.apache.logging.log4j"
LOG4J_GROUP_PATH="org/apache/logging/log4j"

CACHE_DIR="${RESOURCE_DIR}/.log4j-cache/${LOG4J_VERSION}"
WORK_ROOT=""

required_commands=(
    awk
    chmod
    cp
    curl
    find
    grep
    head
    sed
    sort
    tar
    tr
    unzip
)

for command_name in "${required_commands[@]}"; do
    if ! command -v "${command_name}" >/dev/null 2>&1; then
        echo "ERROR: Required command not found: ${command_name}" >&2
        exit 1
    fi
done

if [[ ! -d "${RESOURCE_DIR}" ]]; then
    echo "ERROR: Resource directory does not exist: ${RESOURCE_DIR}" >&2
    exit 1
fi

mkdir -p "${CACHE_DIR}"

WORK_ROOT="$(mktemp -d)"

cleanup() {
    rm -rf "${WORK_ROOT}"
}

trap cleanup EXIT

checksum_command_for_algorithm() {
    local algorithm="$1"

    case "${algorithm}" in
        sha512)
            command -v sha512sum 2>/dev/null || true
            ;;
        sha256)
            command -v sha256sum 2>/dev/null || true
            ;;
        sha1)
            command -v sha1sum 2>/dev/null || true
            ;;
        md5)
            command -v md5sum 2>/dev/null || true
            ;;
        *)
            return 1
            ;;
    esac
}

checksum_length_for_algorithm() {
    local algorithm="$1"

    case "${algorithm}" in
        sha512)
            echo 128
            ;;
        sha256)
            echo 64
            ;;
        sha1)
            echo 40
            ;;
        md5)
            echo 32
            ;;
        *)
            return 1
            ;;
    esac
}

checksum_display_name() {
    local algorithm="$1"

    case "${algorithm}" in
        sha512)
            echo "SHA-512"
            ;;
        sha256)
            echo "SHA-256"
            ;;
        sha1)
            echo "SHA-1"
            ;;
        md5)
            echo "MD5"
            ;;
        *)
            echo "${algorithm}"
            ;;
    esac
}

verify_downloaded_artifact() {
    local artifact_path="$1"
    local artifact_url="$2"

    local algorithms=(
        sha512
        sha256
        sha1
        md5
    )

    local algorithm
    local checksum_command
    local checksum_length
    local checksum_file
    local checksum_url
    local expected_checksum
    local actual_checksum

    for algorithm in "${algorithms[@]}"; do
        checksum_command="$(checksum_command_for_algorithm "${algorithm}")"

        if [[ -z "${checksum_command}" ]]; then
            continue
        fi

        checksum_length="$(checksum_length_for_algorithm "${algorithm}")"
        checksum_file="${artifact_path}.${algorithm}"
        checksum_url="${artifact_url}.${algorithm}"

        rm -f "${checksum_file}"

        if ! curl \
            --fail \
            --location \
            --silent \
            --show-error \
            --connect-timeout 20 \
            --retry 2 \
            --retry-delay 2 \
            --output "${checksum_file}" \
            "${checksum_url}"; then

            rm -f "${checksum_file}"
            continue
        fi

        expected_checksum="$(
            grep -Eo "[[:xdigit:]]{${checksum_length}}" "${checksum_file}" |
                head -n 1 |
                tr '[:upper:]' '[:lower:]'
        )"

        if [[ -z "${expected_checksum}" ]]; then
            rm -f "${checksum_file}"
            continue
        fi

        actual_checksum="$(
            "${checksum_command}" "${artifact_path}" |
                awk '{print $1}' |
                tr '[:upper:]' '[:lower:]'
        )"

        rm -f "${checksum_file}"

        if [[ "${actual_checksum}" != "${expected_checksum}" ]]; then
            echo "ERROR: $(checksum_display_name "${algorithm}") verification failed." >&2
            echo "Artifact: ${artifact_path}" >&2
            echo "Expected: ${expected_checksum}" >&2
            echo "Actual:   ${actual_checksum}" >&2
            return 1
        fi

        echo "      Verified using $(checksum_display_name "${algorithm}")" >&2
        return 0
    done

    echo "ERROR: No usable checksum sidecar was available for:" >&2
    echo "  ${artifact_url}" >&2
    return 1
}

download_log4j_artifact() {
    local artifact_id="$1"

    local filename="${artifact_id}-${LOG4J_VERSION}.jar"
    local cached_jar="${CACHE_DIR}/${filename}"

    local artifact_base_url
    artifact_base_url="${MAVEN_CENTRAL}/${LOG4J_GROUP_PATH}/${artifact_id}/${LOG4J_VERSION}"

    local jar_url="${artifact_base_url}/${filename}"
    local partial="${cached_jar}.partial"

    if [[ -f "${cached_jar}" ]]; then
        if unzip -tq "${cached_jar}" >/dev/null 2>&1; then
            echo "      Using cached artifact: ${filename}" >&2
            printf '%s\n' "${cached_jar}"
            return 0
        fi

        echo "      Removing invalid cached artifact: ${filename}" >&2
        rm -f "${cached_jar}"
    fi

    echo "      Downloading ${LOG4J_GROUP_ID}:${artifact_id}:${LOG4J_VERSION}" >&2

    rm -f "${partial}" "${partial}".sha* "${partial}.md5"

    if ! curl \
        --fail \
        --location \
        --show-error \
        --silent \
        --connect-timeout 20 \
        --retry 2 \
        --retry-delay 2 \
        --retry-connrefused \
        --output "${partial}" \
        "${jar_url}"; then

        rm -f "${partial}"

        echo "ERROR: Maven Central does not contain:" >&2
        echo "  ${LOG4J_GROUP_ID}:${artifact_id}:${LOG4J_VERSION}" >&2
        echo "URL:" >&2
        echo "  ${jar_url}" >&2
        return 1
    fi

    if ! verify_downloaded_artifact "${partial}" "${jar_url}"; then
        rm -f "${partial}"
        return 1
    fi

    if ! unzip -tq "${partial}" >/dev/null; then
        rm -f "${partial}"
        echo "ERROR: Downloaded file is not a valid JAR: ${filename}" >&2
        return 1
    fi

    mv "${partial}" "${cached_jar}"

    printf '%s\n' "${cached_jar}"
}

files_have_matching_digest() {
    local path_a="$1"
    local path_b="$2"

    local algorithm
    local checksum_command

    for algorithm in sha512 sha256 sha1 md5; do
        checksum_command="$(checksum_command_for_algorithm "${algorithm}")"

        if [[ -z "${checksum_command}" ]]; then
            continue
        fi

        local digest_a
        local digest_b

        digest_a="$("${checksum_command}" "${path_a}" | awk '{print $1}')"
        digest_b="$("${checksum_command}" "${path_b}" | awk '{print $1}')"

        [[ "${digest_a}" == "${digest_b}" ]]
        return
    done

    echo "ERROR: No usable checksum command available to compare JAR contents." >&2
    return 1
}

get_log4j_metadata_path() {
    local jar_path="$1"

    unzip -Z1 "${jar_path}" 2>/dev/null |
        grep -E \
            '^META-INF/maven/org\.apache\.logging\.log4j/[^/]+/pom\.properties$' |
        head -n 1
}

read_property_from_jar() {
    local jar_path="$1"
    local metadata_path="$2"
    local property_name="$3"

    unzip -p "${jar_path}" "${metadata_path}" 2>/dev/null |
        sed -n \
            "s/^[[:space:]]*${property_name}[[:space:]]*=[[:space:]]*//p" |
        head -n 1 |
        tr -d '\r'
}

verify_replacement_metadata() {
    local jar_path="$1"
    local expected_artifact_id="$2"

    local metadata_path
    metadata_path="$(get_log4j_metadata_path "${jar_path}" || true)"

    if [[ -z "${metadata_path}" ]]; then
        echo "ERROR: Replacement JAR has no Log4j Maven metadata:" >&2
        echo "  ${jar_path}" >&2
        return 1
    fi

    local actual_group_id
    local actual_artifact_id
    local actual_version

    actual_group_id="$(
        read_property_from_jar \
            "${jar_path}" \
            "${metadata_path}" \
            "groupId"
    )"

    actual_artifact_id="$(
        read_property_from_jar \
            "${jar_path}" \
            "${metadata_path}" \
            "artifactId"
    )"

    actual_version="$(
        read_property_from_jar \
            "${jar_path}" \
            "${metadata_path}" \
            "version"
    )"

    if [[ "${actual_group_id}" != "${LOG4J_GROUP_ID}" ]]; then
        echo "ERROR: Replacement JAR has unexpected groupId:" >&2
        echo "  Expected: ${LOG4J_GROUP_ID}" >&2
        echo "  Actual:   ${actual_group_id}" >&2
        return 1
    fi

    if [[ "${actual_artifact_id}" != "${expected_artifact_id}" ]]; then
        echo "ERROR: Replacement JAR has unexpected artifactId:" >&2
        echo "  Expected: ${expected_artifact_id}" >&2
        echo "  Actual:   ${actual_artifact_id}" >&2
        return 1
    fi

    if [[ "${actual_version}" != "${LOG4J_VERSION}" ]]; then
        echo "ERROR: Replacement JAR has unexpected version:" >&2
        echo "  Expected: ${LOG4J_VERSION}" >&2
        echo "  Actual:   ${actual_version}" >&2
        return 1
    fi
}

process_archive() {
    local archive="$1"

    local archive_name
    archive_name="$(basename "${archive}")"

    local archive_work_dir
    archive_work_dir="${WORK_ROOT}/${archive_name%.tar.gz}"

    local extracted_dir="${archive_work_dir}/extracted"
    local rebuilt_archive="${archive_work_dir}/${archive_name}"

    mkdir -p "${extracted_dir}"

    echo
    echo "Processing: ${archive}"

    echo "  Validating source archive..."

    if ! tar -tzf "${archive}" >/dev/null; then
        echo "ERROR: Invalid tar.gz archive: ${archive}" >&2
        return 1
    fi

    echo "  Extracting..."

    tar -xzf "${archive}" -C "${extracted_dir}"

    local examined_count=0
    local replacement_count=0
    local already_current_count=0
    local skipped_name_count=0
    local renamed_count=0

    while IFS= read -r -d '' jar_path; do
        ((examined_count += 1))

        local metadata_path
        metadata_path="$(get_log4j_metadata_path "${jar_path}" || true)"

        if [[ -z "${metadata_path}" ]]; then
            continue
        fi

        local group_id
        local artifact_id
        local old_version

        group_id="$(
            read_property_from_jar \
                "${jar_path}" \
                "${metadata_path}" \
                "groupId"
        )"

        artifact_id="$(
            read_property_from_jar \
                "${jar_path}" \
                "${metadata_path}" \
                "artifactId"
        )"

        old_version="$(
            read_property_from_jar \
                "${jar_path}" \
                "${metadata_path}" \
                "version"
        )"

        if [[ "${group_id}" != "${LOG4J_GROUP_ID}" ]]; then
            continue
        fi

        if [[ -z "${artifact_id}" || -z "${old_version}" ]]; then
            echo "ERROR: Incomplete Maven metadata in:" >&2
            echo "  ${jar_path}" >&2
            return 1
        fi

        local jar_basename
        jar_basename="$(basename "${jar_path}")"

        local expected_old_name="${artifact_id}-${old_version}.jar"

        if [[ "${jar_basename}" != "${expected_old_name}" ]]; then
            if [[ "${old_version}" != "${LOG4J_VERSION}" ]]; then
                echo "  WARNING: Skipping classified, renamed, or nonstandard Log4j JAR:"
                echo "    ${jar_path#${extracted_dir}/}"
                echo "    Metadata: ${group_id}:${artifact_id}:${old_version}"
                ((skipped_name_count += 1))
                continue
            fi

            # Filename disagrees with the JAR's own Maven metadata, but the
            # metadata already claims the target version. Metadata (like the
            # filename) is just text inside the archive and can be forged, so
            # don't trust it on its own: fetch the real artifact and compare
            # bytes before deciding whether this is a harmless mislabel or a
            # jar making a false version claim.
            local expected_current_name="${artifact_id}-${LOG4J_VERSION}.jar"
            local jar_dir
            jar_dir="$(dirname "${jar_path}")"
            local renamed_path="${jar_dir}/${expected_current_name}"
            local relative_jar_path="${jar_path#${extracted_dir}/}"

            if [[ -e "${renamed_path}" ]]; then
                echo "  WARNING: Skipping mislabeled JAR (rename target already exists):"
                echo "    ${relative_jar_path}"
                echo "    Metadata: ${group_id}:${artifact_id}:${old_version}"
                ((skipped_name_count += 1))
                continue
            fi

            echo "  Filename/metadata mismatch:"
            echo "    ${relative_jar_path}"
            echo "    Filename implies a different version than its Maven metadata (${old_version})."
            echo "    Verifying content against official ${artifact_id}:${LOG4J_VERSION}..."

            local reference_jar
            reference_jar="$(download_log4j_artifact "${artifact_id}")"

            if files_have_matching_digest "${jar_path}" "${reference_jar}"; then
                echo "    Verified identical to official ${artifact_id}:${LOG4J_VERSION}."
                echo "    Renaming to: ${expected_current_name}"

                mv "${jar_path}" "${renamed_path}"

                ((renamed_count += 1))
            else
                echo "ERROR: JAR metadata claims Log4j ${LOG4J_VERSION} but its content does" >&2
                echo "NOT match the official Maven Central artifact. This may indicate" >&2
                echo "tampered or forged metadata; refusing to act automatically." >&2
                echo "  ${jar_path}" >&2
                return 1
            fi

            continue
        fi

        local relative_jar_path="${jar_path#${extracted_dir}/}"

        if [[ "${old_version}" == "${LOG4J_VERSION}" ]]; then
            echo "  Already current:"
            echo "    ${relative_jar_path}"
            echo "    ${artifact_id}:${old_version}"
            ((already_current_count += 1))
            continue
        fi

        echo "  Replacing:"
        echo "    ${relative_jar_path}"
        echo "    ${artifact_id}:${old_version} -> ${artifact_id}:${LOG4J_VERSION}"

        local replacement_jar
        replacement_jar="$(download_log4j_artifact "${artifact_id}")"

        local replacement_tmp="${jar_path}.replacement"

        cp "${replacement_jar}" "${replacement_tmp}"

        if ! unzip -tq "${replacement_tmp}" >/dev/null; then
            rm -f "${replacement_tmp}"
            echo "ERROR: Replacement is not a valid JAR:" >&2
            echo "  ${replacement_jar}" >&2
            return 1
        fi

        if ! verify_replacement_metadata \
            "${replacement_tmp}" \
            "${artifact_id}"; then

            rm -f "${replacement_tmp}"
            return 1
        fi

        chmod --reference="${jar_path}" "${replacement_tmp}"

        mv "${replacement_tmp}" "${jar_path}"

        local new_name="${artifact_id}-${LOG4J_VERSION}.jar"
        local jar_dir
        jar_dir="$(dirname "${jar_path}")"
        local new_path="${jar_dir}/${new_name}"

        if [[ "${new_path}" != "${jar_path}" ]]; then
            if [[ -e "${new_path}" ]]; then
                echo "  WARNING: Cannot rename to ${new_name}, path already exists:"
                echo "    ${new_path}"
                echo "    Leaving replaced JAR under its old filename:"
                echo "    ${relative_jar_path}"
            else
                mv "${jar_path}" "${new_path}"

                echo "    Renamed to: ${new_name}"
            fi
        fi

        ((replacement_count += 1))
    done < <(
        find "${extracted_dir}" \
            -type f \
            -iname '*log4j*.jar' \
            -print0
    )

    echo
    echo "  Examined ${examined_count} filename-matching JAR(s)."
    echo "  Replaced ${replacement_count} Log4j JAR(s)."
    echo "  Already current: ${already_current_count}."
    echo "  Renamed (mislabeled, verified already current): ${renamed_count}."

    if ((skipped_name_count > 0)); then
        echo "  Skipped ${skipped_name_count} classified or renamed JAR(s)."
    fi

    if ((replacement_count == 0 && renamed_count == 0)); then
        echo "  No archive changes required."
        return 0
    fi

    echo "  Rebuilding archive..."

    local top_level_entries=()

    while IFS= read -r -d '' entry; do
        top_level_entries+=("$(basename "${entry}")")
    done < <(
        find "${extracted_dir}" \
            -mindepth 1 \
            -maxdepth 1 \
            -print0
    )

    tar \
        -C "${extracted_dir}" \
        -czf "${rebuilt_archive}" \
        "${top_level_entries[@]}"

    echo "  Validating rebuilt archive..."

    if ! tar -tzf "${rebuilt_archive}" >/dev/null; then
        echo "ERROR: Rebuilt archive validation failed: ${archive}" >&2
        return 1
    fi

    local backup="${archive}.original"

    if [[ ! -e "${backup}" ]]; then
        echo "  Saving original as:"
        echo "    ${backup}"

        mv "${archive}" "${backup}"
    else
        echo "  Original backup already exists:"
        echo "    ${backup}"

        rm -f "${archive}"
    fi

    mv "${rebuilt_archive}" "${archive}"

    echo "  Updated archive:"
    echo "    ${archive}"
}

mapfile -d '' archives < <(
    find "${RESOURCE_DIR}" \
        -maxdepth 1 \
        -type f \
        -name '*.tar.gz' \
        ! -name '*-original.tar.gz' \
        ! -name '*.original.tar.gz' \
        ! -name '*.tar.gz.original' \
        ! -name '*-backup.tar.gz' \
        -print0 |
        sort -z
)

if [[ ${#archives[@]} -eq 0 ]]; then
    echo "ERROR: No eligible .tar.gz archives found in ${RESOURCE_DIR}" >&2
    exit 1
fi

echo "Target Log4j version: ${LOG4J_VERSION}"
echo "Resource directory:   ${RESOURCE_DIR}"
echo "Archives found:       ${#archives[@]}"

for archive in "${archives[@]}"; do
    process_archive "${archive}"
done

echo
echo "Completed successfully."
echo
echo "Original archives are retained with the suffix:"
echo "  .original"
echo
echo "Downloaded Log4j artifacts are cached under:"
echo "  ${CACHE_DIR}"

