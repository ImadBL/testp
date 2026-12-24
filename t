---
package com.bnpp.leasing.batchcasepurge.service;

import com.bnpp.leasing.batchcasepurge.domain.*;
import com.bnpp.leasing.batchcasepurge.repository.RetentionCaseRepository;
import com.bnpp.leasing.batchcasepurge.repository.RetentionImportRepository;

import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;

import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Propagation;
import org.springframework.transaction.annotation.Transactional;

import java.time.Instant;
import java.util.List;

@Slf4j
@Service
@RequiredArgsConstructor
public class FileImportPersistenceService {

    private static final int MAX_ERROR_LENGTH = 4000;

    private final RetentionImportRepository importRepository;
    private final RetentionCaseRepository caseRepository;
    private final ArchiveCaseService archiveCaseService;
    private final CountryService countryService;

    @Transactional(propagation = Propagation.REQUIRES_NEW)
    public RetentionImport startImport(
            String fileName,
            String checksum,
            CaseType caseType,
            String workPath) {

        return importRepository.findByChecksum(checksum)
                .orElseGet(() -> importRepository.save(
                        RetentionImport.builder()
                                .fileName(fileName)
                                .checksum(checksum)
                                .caseType(caseType)
                                .workPath(workPath)
                                .status(ImportStatus.IMPORTING)
                                .receivedAt(Instant.now())
                                .build()
                ));
    }

    @Transactional(propagation = Propagation.REQUIRES_NEW)
    public int saveCases(
            CaseType caseType,
            String businessReference,
            List<CaseInfo> cases) {

        if (cases == null) {
            throw new IllegalArgumentException(
                    "AMX response must not be null"
            );
        }

        int insertedCount = 0;

        for (CaseInfo caseInfo : cases) {

            validateCase(caseInfo);

            String caseReference = caseInfo.caseReference();

            if (caseRepository.existsByCaseTypeAndCaseReference(
                    caseType, caseReference)) {

                log.debug(
                        "Case already imported: type={}, reference={}",
                        caseType, caseReference
                );

                continue;
            }

            Country country = caseInfo.country() != null
                    ? countryService.findByCode(caseInfo.country())
                    : null;

            boolean archiveRequired = requiresArchive(caseType);

            ArchiveCase archiveCase = archiveRequired
                    ? archiveCaseService.getOrCreateForPurge(
                            caseReference,
                            caseType.name()
                    )
                    : null;

            PurgeStatus purgeStatus =
                    archiveRequired
                            && archiveCase.getArchiveStatus()
                               != ArchiveStatus.ARCHIVED
                            ? PurgeStatus.BLOCKED
                            : PurgeStatus.READY;

            RetentionCase retentionCase = RetentionCase.builder()
                    .caseType(caseType)
                    .caseReference(caseReference)
                    .caseId(caseInfo.caseIdentifier())
                    .caseStatus(caseInfo.caseStatus())
                    .contractId(businessReference)
                    .country(country)
                    .archiveCase(archiveCase)
                    .eligible(true)
                    .purgeStatus(purgeStatus)
                    .purgeAttemptCount(0)
                    .createdAt(Instant.now())
                    .updatedAt(Instant.now())
                    .build();

            caseRepository.save(retentionCase);

            insertedCount++;

            log.info(
                    "Case imported: type={}, reference={}, status={}",
                    caseType, caseReference, purgeStatus
            );
        }

        return insertedCount;
    }

    @Transactional(propagation = Propagation.REQUIRES_NEW)
    public void completeImport(
            Long importId,
            int totalLines,
            int importedLines,
            int errorLines) {

        RetentionImport retentionImport = findImport(importId);

        if (retentionImport.getStatus() != ImportStatus.IMPORTING) {
            return;
        }

        retentionImport.setTotalLines(totalLines);
        retentionImport.setImportedLines(importedLines);
        retentionImport.setErrorLines(errorLines);
        retentionImport.setImportedAt(Instant.now());
        retentionImport.setErrorMessage(null);
        retentionImport.setStatus(ImportStatus.IMPORTED);

        importRepository.save(retentionImport);

        log.info("File import completed: id={}", importId);
    }

    @Transactional(propagation = Propagation.REQUIRES_NEW)
    public void markDone(Long importId, String donePath) {

        RetentionImport retentionImport = findImport(importId);

        if (retentionImport.getStatus() != ImportStatus.IMPORTED) {
            return;
        }

        retentionImport.setDonePath(donePath);
        retentionImport.setFinishedAt(Instant.now());

        retentionImport.setStatus(
                retentionImport.getErrorLines() > 0
                        ? ImportStatus.DONE_WITH_ERRORS
                        : ImportStatus.DONE
        );

        importRepository.save(retentionImport);
    }

    @Transactional(propagation = Propagation.REQUIRES_NEW)
    public void markRetryableError(
            Long importId,
            String errorMessage) {

        RetentionImport retentionImport = findImport(importId);

        if (retentionImport.getStatus() != ImportStatus.IMPORTING) {
            return;
        }

        retentionImport.setErrorMessage(truncate(errorMessage));

        // Keep IMPORTING status to allow file reprocessing.
        importRepository.save(retentionImport);

        log.warn(
                "File import will be retried: id={}, error={}",
                importId, errorMessage
        );
    }

    @Transactional(propagation = Propagation.REQUIRES_NEW)
    public void markRejected(
            Long importId,
            String errorMessage) {

        RetentionImport retentionImport = findImport(importId);

        retentionImport.setStatus(ImportStatus.REJECTED);
        retentionImport.setErrorMessage(truncate(errorMessage));
        retentionImport.setFinishedAt(Instant.now());

        importRepository.save(retentionImport);
    }

    private RetentionImport findImport(Long importId) {

        return importRepository.findById(importId)
                .orElseThrow(() -> new IllegalArgumentException(
                        "Import not found: " + importId
                ));
    }

    private boolean requiresArchive(CaseType caseType) {

        return switch (caseType) {
            case CS_CONTRACT, PAYOUT_CONTRACT -> true;
            case TBC, PAYOUT_PROPOSAL -> false;
        };
    }

    private void validateCase(CaseInfo caseInfo) {

        if (caseInfo == null
                || caseInfo.caseReference() == null
                || caseInfo.caseReference().isBlank()) {

            throw new IllegalArgumentException(
                    "Invalid AMX case: missing case reference"
            );
        }
    }

    private String truncate(String value) {

        if (value == null || value.isBlank()) {
            return "Unknown error";
        }

        return value.length() > MAX_ERROR_LENGTH
                ? value.substring(0, MAX_ERROR_LENGTH)
                : value;
    }
}
