--
private void validateCase(RetentionCase retentionCase) {

    CaseType caseType = retentionCase.getCaseType();

    if (caseType == null) {
        throw new InvalidPurgeConfigurationException(
                "Missing case type"
        );
    }

    if (!retentionCase.isEligible()) {
        throw new InvalidPurgeConfigurationException(
                "Case is not eligible for purge"
        );
    }

    if (!caseType.requiresArchive()) {
        return;
    }

    ArchiveCase archiveCase = retentionCase.getArchiveCase();

    if (archiveCase == null) {
        throw new InvalidPurgeConfigurationException(
                "Missing mandatory archive"
        );
    }

    if (archiveCase.getArchiveStatus() != ArchiveStatus.ARCHIVED) {
        throw new InvalidPurgeConfigurationException(
                "Mandatory archive not confirmed"
        );
    }
}



public void purge(Long id, String workerId) {

    RetentionCase retentionCase = findCase(id);

    if (!canBeProcessedBy(retentionCase, workerId)) {
        logIgnored(retentionCase, workerId);
        return;
    }

    purgeCommon(retentionCase);
}




private void purgeCommon(RetentionCase retentionCase) {

    try {

        validateCase(retentionCase);

        purgeCase(retentionCase);

        markPurged(retentionCase);

        log.info(
                "Case successfully purged: type={}, reference={}",
                retentionCase.getCaseType(),
                retentionCase.getCaseReference()
        );

    } catch (InvalidPurgeConfigurationException exception) {

        markFinalFailure(retentionCase, exception);

        log.error(
                "Invalid purge configuration: reference={}",
                retentionCase.getCaseReference(),
                exception
        );

    } catch (Exception exception) {

        markTechnicalFailure(retentionCase, exception);

        log.error(
                "Technical purge failure: reference={}",
                retentionCase.getCaseReference(),
                exception
        );

    } finally {

        releaseClaim(retentionCase);

        retentionCase.setUpdatedAt(Instant.now());

        repository.save(retentionCase);
    }
}




@Override
public boolean exists(String caseReference) {

    try {

        String caseRef = caseService.findCase(
                caseReference,
                CaseEnum.TOCOMPLETE
        );

        return caseRef != null && !caseRef.isBlank();

    } catch (Exception exception) {

        throw new IllegalStateException(
                "Unable to check AMX case existence: "
                        + caseReference,
                exception
        );
    }
}




findEligibleTbcCases(
        int limit,
        int purgeAfterMonth
)



@Override
public List<CaseInfo> findEligibleCases(
        CaseType caseType,
        int limit,
        int purgeAfterMonth) {

    if (caseType == null || !caseType.isAutomatic()) {

        throw new IllegalArgumentException(
                "Unsupported automatic case type: " + caseType
        );
    }

    if (limit <= 0) {
        return List.of();
    }

    return switch (caseType) {

        case TBC ->
                searchEligibleTbcCases(
                        limit,
                        purgeAfterMonth
                );

        case PAYOUT_PROPOSAL ->
                searchEligiblePayoutProposals(
                        limit,
                        purgeAfterMonth
                );

        default ->
                throw new IllegalArgumentException(
                        "Unsupported case type: " + caseType
                );
    };
}






package com.bnpp.leasing.batchcasepurge.batch.tasklet;

import com.bnpp.leasing.batchcasepurge.service.CaseClaimService;
import com.bnpp.leasing.batchcasepurge.service.ProcessingWindowService;
import com.bnpp.leasing.batchcasepurge.service.PurgeService;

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
public class FilePurgeTasklet implements Tasklet {

    private final CaseClaimService claimService;
    private final PurgeService purgeService;
    private final ProcessingWindowService windowService;

    private final int pageSize;

    @Override
    public RepeatStatus execute(
            StepContribution contribution,
            ChunkContext chunkContext) {

        if (!windowService.canTakeNewWork()) {

            log.info("File purge processing window closed");

            return RepeatStatus.FINISHED;
        }

        String workerId = "file-purge-" + UUID.randomUUID();

        List<Long> ids = claimService.claimFilePurge(
                pageSize,
                workerId
        );

        if (ids.isEmpty()) {
            return RepeatStatus.FINISHED;
        }

        log.info(
                "{} contract cases claimed by {}",
                ids.size(),
                workerId
        );

        for (Long id : ids) {
            purgeService.purge(id, workerId);
        }

        return windowService.canTakeNewWork()
                ? RepeatStatus.CONTINUABLE
                : RepeatStatus.FINISHED;
    }
}











package com.bnpp.leasing.batchcasepurge.batch.tasklet;

import com.bnpp.leasing.batchcasepurge.domain.CaseType;
import com.bnpp.leasing.batchcasepurge.service.CaseClaimService;
import com.bnpp.leasing.batchcasepurge.service.ProcessingWindowService;
import com.bnpp.leasing.batchcasepurge.service.PurgeService;
import com.bnpp.leasing.batchcasepurge.service.TbcDiscoveryService;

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
public class TbcPurgeTasklet implements Tasklet {

    private final TbcDiscoveryService discoveryService;
    private final CaseClaimService claimService;
    private final PurgeService purgeService;
    private final ProcessingWindowService windowService;

    private final int maxCases;
    private final int purgeAfterMonth;

    @Override
    public RepeatStatus execute(
            StepContribution contribution,
            ChunkContext chunkContext) {

        if (!windowService.canTakeNewWork()) {
            return RepeatStatus.FINISHED;
        }

        String workerId =
                "automatic-purge-" + UUID.randomUUID();

        // Process existing cases first.
        List<Long> ids = claimService.claimAutomaticPurge(
                maxCases,
                workerId
        );

        if (ids.isEmpty()) {

            discoverAutomaticCases();

            if (!windowService.canTakeNewWork()) {
                return RepeatStatus.FINISHED;
            }

            ids = claimService.claimAutomaticPurge(
                    maxCases,
                    workerId
            );
        }

        if (ids.isEmpty()) {
            return RepeatStatus.FINISHED;
        }

        for (Long id : ids) {
            purgeService.purge(id, workerId);
        }

        return windowService.canTakeNewWork()
                ? RepeatStatus.CONTINUABLE
                : RepeatStatus.FINISHED;
    }

    private void discoverAutomaticCases() {

        for (CaseType caseType : CaseType.values()) {

            if (!caseType.isAutomatic()) {
                continue;
            }

            if (!windowService.canTakeNewWork()) {
                break;
            }

            try {

                int discovered = discoveryService.discover(
                        caseType,
                        maxCases,
                        purgeAfterMonth
                );

                log.info(
                        "Automatic discovery: type={}, count={}",
                        caseType,
                        discovered
                );

            } catch (Exception exception) {

                log.error(
                        "Automatic discovery failed: type={}",
                        caseType,
                        exception
                );
            }
        }
    }
}






@Bean
FilePurgeTasklet filePurgeTasklet(
        CaseClaimService claimService,
        PurgeService purgeService,
        ProcessingWindowService windowService,
        @Value("${retention.purge.page-size:50}")
        int pageSize) {

    return new FilePurgeTasklet(
            claimService,
            purgeService,
            windowService,
            pageSize
    );
}





@Bean
TbcPurgeTasklet tbcPurgeTasklet(
        TbcDiscoveryService discoveryService,
        CaseClaimService claimService,
        PurgeService purgeService,
        ProcessingWindowService windowService,
        TbcProperties properties) {

    return new TbcPurgeTasklet(
            discoveryService,
            claimService,
            purgeService,
            windowService,
            properties.maxCasesPerSearch(),
            properties.purgeAfterMonth()
    );
}





