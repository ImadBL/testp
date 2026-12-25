---
@Transactional
public ArchiveCase getOrCreateForPurge(
        String caseReference,
        String caseType) {

    CaseType type = CaseType.valueOf(caseType);

    if (!type.requiresArchive()) {

        throw new IllegalArgumentException(
                "Archive not required for case type: " + type
        );
    }

    return archiveCaseRepository
            .findByCaseReferenceAndCaseType(
                    caseReference,
                    caseType
            )
            .orElseGet(() -> createArchiveCase(
                    caseReference,
                    caseType
            ));
}


private ArchiveCase createArchiveCase(
        String caseReference,
        String caseType) {

    Instant now = Instant.now();

    ArchiveCase archiveCase = ArchiveCase.builder()
            .caseReference(caseReference)
            .caseType(caseType)
            .source(ArchiveSource.PURGE)
            .archiveStatus(ArchiveStatus.PENDING)
            .createdAt(now)
            .updatedAt(now)
            .build();

    return archiveCaseRepository.save(archiveCase);
}


public enum ArchiveStatus {

    NOT_REQUIRED,
    PENDING,
    IN_PROGRESS,
    REQUESTED,
    ARCHIVED,
    ERROR_RETRYABLE,
    ERROR_FINAL
}


package com.bnpp.leasing.batchcasepurge.domain;

public enum ArchiveResult {

    REQUESTED,
    ARCHIVED
}



private ArchiveResult archive(ArchiveCase archiveCase) {

    // Existing GED/TIBCO integration.
    // Submit or verify the archive request.

    throw new UnsupportedOperationException(
            "GED archive integration must be implemented"
    );
}


private void applyArchiveResult(
        ArchiveCase archiveCase,
        ArchiveResult result) {

    switch (result) {

        case REQUESTED ->
                archiveCase.setArchiveStatus(
                        ArchiveStatus.REQUESTED
                );

        case ARCHIVED ->
                archiveCase.setArchiveStatus(
                        ArchiveStatus.ARCHIVED
                );
    }

    archiveCase.setLastError(null);
    archiveCase.setUpdatedAt(Instant.now());
}



archive(archiveCase);
markArchived(archiveCase);



ArchiveResult result = archive(archiveCase);

applyArchiveResult(archiveCase, result);



@Modifying(
        clearAutomatically = true,
        flushAutomatically = true
)
@Query("""
    UPDATE RetentionCase rc
    SET rc.purgeStatus = :ready,
        rc.updatedAt = :now
    WHERE rc.purgeStatus = :blocked
      AND rc.eligible = true
      AND rc.caseType IN :caseTypes
      AND rc.archiveCase.id IN (
          SELECT ac.id
          FROM ArchiveCase ac
          WHERE ac.archiveStatus = :archived
      )
    """)
int releaseArchivedCasesForPurge(

        @Param("caseTypes")
        Collection<CaseType> caseTypes,

        @Param("blocked")
        PurgeStatus blocked,

        @Param("ready")
        PurgeStatus ready,

        @Param("archived")
        ArchiveStatus archived,

        @Param("now")
        Instant now
);



package com.bnpp.leasing.batchcasepurge.service;

import com.bnpp.leasing.batchcasepurge.domain.*;
import com.bnpp.leasing.batchcasepurge.repository.RetentionCaseRepository;

import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;

import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.transaction.annotation.Propagation;

import java.time.Instant;
import java.util.EnumSet;

@Slf4j
@Service
@RequiredArgsConstructor
public class PurgePreparationService {

    private final RetentionCaseRepository repository;

    @Transactional(propagation = Propagation.REQUIRES_NEW)
    public int releaseArchivedCases() {

        int releasedCases =
                repository.releaseArchivedCasesForPurge(

                        EnumSet.of(
                                CaseType.CS_CONTRACT,
                                CaseType.PAYOUT_CONTRACT
                        ),

                        PurgeStatus.BLOCKED,
                        PurgeStatus.READY,
                        ArchiveStatus.ARCHIVED,
                        Instant.now()
                );

        if (releasedCases > 0) {

            log.info(
                    "{} archived cases released for purge",
                    releasedCases
            );
        }

        return releasedCases;
    }
}








package com.bnpp.leasing.batchcasepurge.batch.tasklet;

import com.bnpp.leasing.batchcasepurge.service.ArchiveService;
import com.bnpp.leasing.batchcasepurge.service.CaseClaimService;
import com.bnpp.leasing.batchcasepurge.service.ProcessingWindowService;
import com.bnpp.leasing.batchcasepurge.service.PurgePreparationService;

import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;

import org.springframework.batch.core.scope.context.ChunkContext;
import org.springframework.batch.core.step.StepContribution;
import org.springframework.batch.core.step.tasklet.Tasklet;
import org.springframework.batch.infrastructure.repeat.RepeatStatus;

import java.util.List;
import java.util.UUID;

@Slf4j
@RequiredArgsConstructor
public class ArchiveTasklet implements Tasklet {

    private final CaseClaimService claimService;
    private final ArchiveService archiveService;
    private final ProcessingWindowService windowService;
    private final PurgePreparationService preparationService;

    private final int pageSize;

    @Override
    public RepeatStatus execute(
            StepContribution contribution,
            ChunkContext chunkContext) {

        if (!windowService.canTakeNewWork()) {

            log.info("Archive processing window closed");

            return RepeatStatus.FINISHED;
        }

        String workerId =
                "archive-" + UUID.randomUUID();

        List<Long> ids = claimService.claimArchive(
                pageSize,
                workerId
        );

        if (ids.isEmpty()) {

            preparationService.releaseArchivedCases();

            return RepeatStatus.FINISHED;
        }

        log.info(
                "{} archive cases claimed by {}",
                ids.size(),
                workerId
        );

        for (Long id : ids) {

            archiveService.process(
                    id,
                    workerId
            );
        }

        preparationService.releaseArchivedCases();

        return ids.size() >= pageSize
                && windowService.canTakeNewWork()

                ? RepeatStatus.CONTINUABLE
                : RepeatStatus.FINISHED;
    }
}












@Bean
ArchiveTasklet archiveTasklet(
        CaseClaimService claimService,
        ArchiveService archiveService,
        ProcessingWindowService windowService,
        PurgePreparationService preparationService,

        @Value("${retention.archive.max-cases:50}")
        int pageSize) {

    return new ArchiveTasklet(
            claimService,
            archiveService,
            windowService,
            preparationService,
            pageSize
    );
}
