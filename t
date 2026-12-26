private String calculateLimitDate(int purgeAfterMonth) {

    DateTimeFormatter formatter =
            DateTimeFormatter.ofPattern(
                    "yyyy-MM-dd'T'HH:mm:ss'Z'"
            );

    return ZonedDateTime.now(ZoneOffset.UTC)
            .minusMonths(purgeAfterMonth)
            .withHour(0)
            .withMinute(0)
            .withSecond(0)
            .withNano(0)
            .format(formatter);
}

private Map<String, String> buildTbcCriteria(
        int purgeAfterMonth) {

    Map<String, String> criteria = new HashMap<>();

    criteria.put(
            "common.creationDate",
            calculateLimitDate(purgeAfterMonth)
    );

    return criteria;
}

private Map<String, String> buildPayoutProposalCriteria(
        int purgeAfterMonth) {

    Map<String, String> criteria = new HashMap<>();

    criteria.put(
            "common.creationDate",
            calculateLimitDate(purgeAfterMonth)
    );

    // Add the validated Payout Proposal
    // business status criteria.

    return criteria;
}

private List<CaseInfo> searchEligiblePayoutProposals(
        int limit,
        int purgeAfterMonth) {

    throw new UnsupportedOperationException(
            "Payout Proposal AMX criteria not configured"
    );
}

@Override
public List<CaseInfo> findCasesByBusinessReference(
        CaseType caseType,
        String businessReference) {

    if (caseType == null || !caseType.isFileBased()) {

        throw new IllegalArgumentException(
                "Unsupported file-based case type: " + caseType
        );
    }

    if (businessReference == null
            || businessReference.isBlank()) {

        throw new IllegalArgumentException(
                "Business reference must not be empty"
        );
    }

    String reference = businessReference.strip();

    return switch (caseType) {

        case PAYOUT_CONTRACT ->
                searchPayoutContractCases(reference);

        case CS_CONTRACT ->
                searchCsContractCases(reference);

        default ->
                throw new IllegalArgumentException(
                        "Unsupported case type: " + caseType
                );
    };
}

private List<CaseInfo> searchPayoutContractCases(
        String businessReference) {

    throw new UnsupportedOperationException(
            "Payout Contract AMX search not configured"
    );
}

private List<CaseInfo> searchCsContractCases(
        String businessReference) {

    throw new UnsupportedOperationException(
            "CS Contract AMX search not configured"
    );
}

caseService.findCase(
        caseReference,
        CaseEnum.TOCOMPLETE
);

@Override
public boolean exists(
        CaseType caseType,
        String caseReference) {

    CaseEnum amxCaseType = resolveAmxCaseType(caseType);

    try {

        String result = caseService.findCase(
                caseReference,
                amxCaseType
        );

        return result != null && !result.isBlank();

    } catch (Exception exception) {

        throw new IllegalStateException(
                "Unable to verify case existence: "
                        + caseReference,
                exception
        );
    }
}

private CaseEnum resolveAmxCaseType(CaseType caseType) {

    return switch (caseType) {

        case TBC -> CaseEnum.TOCOMPLETE;

        case PAYOUT_PROPOSAL,
             PAYOUT_CONTRACT,
             CS_CONTRACT ->

                throw new UnsupportedOperationException(
                        "AMX case type not configured: "
                                + caseType
                );
    };
}

import org.springframework.boot.context.properties.ConfigurationProperties;

import java.time.Duration;

@ConfigurationProperties(prefix = "retention.retry")
public record RetryProperties(

        Duration initialDelay,

        Duration maxDelay

) {

    public RetryProperties {

        if (initialDelay == null
                || initialDelay.isNegative()
                || initialDelay.isZero()) {

            throw new IllegalArgumentException(
                    "Initial retry delay must be positive"
            );
        }

        if (maxDelay == null
                || maxDelay.compareTo(initialDelay) < 0) {

            throw new IllegalArgumentException(
                    "Invalid maximum retry delay"
            );
        }
    }
}

@Lock(LockModeType.PESSIMISTIC_WRITE)
@Query("""
    SELECT rc
    FROM RetentionCase rc
    WHERE rc.caseType IN :caseTypes
      AND rc.eligible = true
      AND (
          (
              rc.purgeStatus IN :statuses
              AND (
                  rc.nextRetryAt IS NULL
                  OR rc.nextRetryAt <= :now
              )
              AND (
                  rc.claimedAt IS NULL
                  OR rc.claimedAt < :expiredBefore
              )
          )
          OR
          (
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

        @Param("now")
        Instant now,

        @Param("expiredBefore")
        Instant expiredBefore,

        Pageable pageable
);

Instant now = clock.instant();

Instant expiredBefore =
        now.minus(Duration.ofMinutes(30));

List<RetentionCase> candidates =
        retentionCaseRepository.findPurgeCandidates(

                caseTypes,

                EnumSet.of(
                        PurgeStatus.READY,
                        PurgeStatus.ERROR_RETRYABLE
                ),

                PurgeStatus.IN_PROGRESS,

                now,

                expiredBefore,

                PageRequest.of(0, limit)
        );

        private void markTechnicalFailure(
        RetentionCase retentionCase,
        Exception exception) {

    int attemptCount =
            retentionCase.getPurgeAttemptCount() + 1;

    retentionCase.setPurgeAttemptCount(attemptCount);

    retentionCase.setLastError(exception.getMessage());

    if (retryPolicyService.hasReachedMaxAttempts(
            attemptCount,
            properties.maxAttempts())) {

        retentionCase.setPurgeStatus(
                PurgeStatus.ERROR_FINAL
        );

        retentionCase.setNextRetryAt(null);

    } else {

        retentionCase.setPurgeStatus(
                PurgeStatus.ERROR_RETRYABLE
        );

        retentionCase.setNextRetryAt(
                retryPolicyService.calculateNextRetryAt(
                        attemptCount
                )
        );
    }

    log.error(
            "Purge failed: reference={}, attempt={}, status={}",
            retentionCase.getCaseReference(),
            attemptCount,
            retentionCase.getPurgeStatus(),
            exception
    );
}
