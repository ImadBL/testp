---
boolean existsByCaseTypeAndCaseReference(
        CaseType caseType,
        String caseReference
);

Optional<RetentionCase> findByCaseTypeAndCaseReference(
        CaseType caseType,
        String caseReference
);

long countByCaseTypeInAndPurgeStatusIn(
        Collection<CaseType> caseTypes,
        Collection<PurgeStatus> purgeStatuses
);


@Lock(LockModeType.PESSIMISTIC_WRITE)
@Query("""
    SELECT rc
    FROM RetentionCase rc
    WHERE rc.caseType IN :caseTypes
      AND rc.eligible = true
      AND (
          (
              rc.purgeStatus IN :statuses
              AND rc.claimedBy IS NULL
          )
          OR (
              rc.purgeStatus = :inProgress
              AND rc.claimedAt < :expiredBefore
          )
      )
    ORDER BY rc.id
    """)
List<RetentionCase> findPurgeCandidates(
        @Param("caseTypes")
        Collection<CaseType> caseTypes,

        @Param("statuses")
        Collection<PurgeStatus> statuses,

        @Param("inProgress")
        PurgeStatus inProgress,

        @Param("expiredBefore")
        Instant expiredBefore,

        Pageable pageable
);



import jakarta.persistence.LockModeType;
import org.springframework.data.jpa.repository.Lock;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;
import org.springframework.data.domain.Pageable;

import java.time.Instant;
import java.util.Collection;
import java.util.List;
import java.util.Optional;



package com.bnpp.leasing.batchcasepurge.service;

import com.bnpp.leasing.batchcasepurge.domain.*;
import com.bnpp.leasing.batchcasepurge.repository.*;

import lombok.RequiredArgsConstructor;

import org.springframework.data.domain.PageRequest;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.transaction.annotation.Propagation;

import java.time.Instant;
import java.time.Duration;
import java.util.EnumSet;
import java.util.List;
import java.util.Set;

@Service
@RequiredArgsConstructor
public class CaseClaimService {

    private static final Duration CLAIM_TIMEOUT =
            Duration.ofMinutes(30);

    private static final Set<PurgeStatus> PURGE_STATUSES =
            EnumSet.of(
                    PurgeStatus.READY,
                    PurgeStatus.ERROR_RETRYABLE
            );

    private final RetentionCaseRepository retentionCaseRepository;
    private final ArchiveCaseRepository archiveCaseRepository;

    @Transactional(propagation = Propagation.REQUIRES_NEW)
    public List<Long> claimFilePurge(
            int limit,
            String worker) {

        return claimPurge(
                EnumSet.of(
                        CaseType.CS_CONTRACT,
                        CaseType.PAYOUT_CONTRACT
                ),
                limit,
                worker
        );
    }

    @Transactional(propagation = Propagation.REQUIRES_NEW)
    public List<Long> claimAutomaticPurge(
            int limit,
            String worker) {

        return claimPurge(
                EnumSet.of(
                        CaseType.TBC,
                        CaseType.PAYOUT_PROPOSAL
                ),
                limit,
                worker
        );
    }

    private List<Long> claimPurge(
            Set<CaseType> caseTypes,
            int limit,
            String worker) {

        if (limit <= 0) {
            return List.of();
        }

        Instant now = Instant.now();

        List<RetentionCase> cases =
                retentionCaseRepository.findPurgeCandidates(
                        caseTypes,
                        PURGE_STATUSES,
                        PurgeStatus.IN_PROGRESS,
                        now.minus(CLAIM_TIMEOUT),
                        PageRequest.of(0, limit)
                );

        cases.forEach(retentionCase -> {

            retentionCase.setPurgeStatus(
                    PurgeStatus.IN_PROGRESS
            );

            retentionCase.setClaimedBy(worker);
            retentionCase.setClaimedAt(now);
            retentionCase.setUpdatedAt(now);
        });

        retentionCaseRepository.saveAll(cases);

        return cases.stream()
                .map(RetentionCase::getId)
                .toList();
    }

    @Transactional(propagation = Propagation.REQUIRES_NEW)
    public List<Long> claimArchive(
            int limit,
            String worker) {

        if (limit <= 0) {
            return List.of();
        }

        Instant now = Instant.now();

        List<ArchiveCase> cases =
                archiveCaseRepository.findArchiveCandidates(
                        List.of(
                                ArchiveStatus.PENDING,
                                ArchiveStatus.REQUESTED,
                                ArchiveStatus.ERROR_RETRYABLE
                        ),
                        ArchiveStatus.IN_PROGRESS,
                        now.minus(CLAIM_TIMEOUT),
                        PageRequest.of(0, limit)
                );

        cases.forEach(archiveCase -> {

            archiveCase.setArchiveStatus(
                    ArchiveStatus.IN_PROGRESS
            );

            archiveCase.setClaimedBy(worker);
            archiveCase.setClaimedAt(now);
            archiveCase.setUpdatedAt(now);
        });

        archiveCaseRepository.saveAll(cases);

        return cases.stream()
                .map(ArchiveCase::getId)
                .toList();
    }
}




