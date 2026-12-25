@Column(name = "TBC_PURGED")
private long tbcPurged;

@Column(name = "PAYOUT_PROPOSAL_PURGED")
private long payoutProposalPurged;

@Column(name = "PAYOUT_CONTRACT_PURGED")
private long payoutContractPurged;

@Column(name = "CS_CONTRACT_PURGED")
private long csContractPurged;

@Column(name = "TBC_PURGE_ERROR")
private long tbcPurgeError;

@Column(name = "PAYOUT_PROPOSAL_PURGE_ERROR")
private long payoutProposalPurgeError;

@Column(name = "PAYOUT_CONTRACT_PURGE_ERROR")
private long payoutContractPurgeError;

@Column(name = "CS_CONTRACT_PURGE_ERROR")
private long csContractPurgeError;






public long getPurgedCount(CaseType caseType) {

    return switch (caseType) {

        case TBC -> tbcPurged;

        case PAYOUT_PROPOSAL -> payoutProposalPurged;

        case PAYOUT_CONTRACT -> payoutContractPurged;

        case CS_CONTRACT -> csContractPurged;
    };
}

public long getErrorCount(CaseType caseType) {

    return switch (caseType) {

        case TBC -> tbcPurgeError;

        case PAYOUT_PROPOSAL -> payoutProposalPurgeError;

        case PAYOUT_CONTRACT -> payoutContractPurgeError;

        case CS_CONTRACT -> csContractPurgeError;
    };
}

public void setPurgedCount(
        CaseType caseType,
        long count) {

    switch (caseType) {

        case TBC -> tbcPurged = count;

        case PAYOUT_PROPOSAL ->
                payoutProposalPurged = count;

        case PAYOUT_CONTRACT ->
                payoutContractPurged = count;

        case CS_CONTRACT ->
                csContractPurged = count;
    }
}

public void setErrorCount(
        CaseType caseType,
        long count) {

    switch (caseType) {

        case TBC -> tbcPurgeError = count;

        case PAYOUT_PROPOSAL ->
                payoutProposalPurgeError = count;

        case PAYOUT_CONTRACT ->
                payoutContractPurgeError = count;

        case CS_CONTRACT ->
                csContractPurgeError = count;
    }
}








package com.bnpp.leasing.batchcasepurge.dto;

import com.bnpp.leasing.batchcasepurge.domain.CaseType;

import java.util.Collections;
import java.util.EnumMap;
import java.util.Map;

public record PurgeMetricsDTO(
        Map<CaseType, Long> counts) {

    public PurgeMetricsDTO {

        Map<CaseType, Long> normalized =
                new EnumMap<>(CaseType.class);

        for (CaseType type : CaseType.values()) {

            normalized.put(
                    type,
                    counts == null
                            ? 0L
                            : counts.getOrDefault(type, 0L)
            );
        }

        counts = Collections.unmodifiableMap(normalized);
    }

    public long getCount(CaseType type) {

        return counts.getOrDefault(type, 0L);
    }

    public long getTotalRecordCount() {

        return counts.values()
                .stream()
                .mapToLong(Long::longValue)
                .sum();
    }

    public long getTbcRecordCount() {
        return getCount(CaseType.TBC);
    }

    public long getPayoutProposalRecordCount() {
        return getCount(CaseType.PAYOUT_PROPOSAL);
    }

    public long getPayoutContractRecordCount() {
        return getCount(CaseType.PAYOUT_CONTRACT);
    }

    public long getCsContractRecordCount() {
        return getCount(CaseType.CS_CONTRACT);
    }

    public static PurgeMetricsDTO empty() {

        return new PurgeMetricsDTO(Map.of());
    }
}








package com.bnpp.leasing.batchcasepurge.dto;

import com.bnpp.leasing.batchcasepurge.domain.CaseType;

import java.util.Collections;
import java.util.EnumMap;
import java.util.Map;

public record ErrorRatesDTO(

        Map<CaseType, Double> rates,

        double totalErrorRate

) {

    public ErrorRatesDTO {

        Map<CaseType, Double> normalized =
                new EnumMap<>(CaseType.class);

        for (CaseType type : CaseType.values()) {

            normalized.put(
                    type,
                    rates == null
                            ? 0.0
                            : rates.getOrDefault(type, 0.0)
            );
        }

        rates = Collections.unmodifiableMap(normalized);
    }

    public double getRate(CaseType type) {

        return rates.getOrDefault(type, 0.0);
    }

    public double getTotalErrorRate() {
        return totalErrorRate;
    }

    public double getTbcErrorRate() {
        return getRate(CaseType.TBC);
    }

    public double getPayoutProposalErrorRate() {
        return getRate(CaseType.PAYOUT_PROPOSAL);
    }

    public double getPayoutContractErrorRate() {
        return getRate(CaseType.PAYOUT_CONTRACT);
    }

    public double getCsContractErrorRate() {
        return getRate(CaseType.CS_CONTRACT);
    }
}



package com.bnpp.leasing.batchcasepurge.repository.projection;

import com.bnpp.leasing.batchcasepurge.domain.CaseType;

public interface CaseTypeCount {

    CaseType getCaseType();

    Long getTotal();
}



@Query("""
    SELECT rc.caseType AS caseType,
           COUNT(rc) AS total
    FROM RetentionCase rc
    WHERE rc.purgeStatus = :status
      AND rc.purgeDate >= :start
      AND rc.purgeDate < :end
    GROUP BY rc.caseType
    """)
List<CaseTypeCount> countPurgedByCaseType(

        @Param("status")
        PurgeStatus status,

        @Param("start")
        Instant start,

        @Param("end")
        Instant end
);





@Query("""
    SELECT rc.caseType AS caseType,
           COUNT(rc) AS total
    FROM RetentionCase rc
    WHERE rc.purgeStatus IN :statuses
      AND rc.updatedAt >= :start
      AND rc.updatedAt < :end
    GROUP BY rc.caseType
    """)
List<CaseTypeCount> countErrorsByCaseType(

        @Param("statuses")
        Collection<PurgeStatus> statuses,

        @Param("start")
        Instant start,

        @Param("end")
        Instant end
);






import com.bnpp.leasing.batchcasepurge
        .repository.projection.CaseTypeCount;

import java.time.Instant;
import java.util.Collection;
import java.util.List;


@Transactional
public void finalizeReport() {

    PurgeCycleEntity report = purgeReportRepository

            .findFirstByPurgeEndTimeIsNullOrderByPurgeStartTimeDesc()

            .orElseThrow(() ->
                    new IllegalStateException(
                            "No active purge report found"
                    )
            );

    ZoneId zone = ZoneId.of("Europe/Paris");

    Instant endInstant = clock.instant();

    LocalDateTime endTime =
            LocalDateTime.ofInstant(endInstant, zone);

    Instant startInstant = report
            .getPurgeStartTime()
            .atZone(zone)
            .toInstant();

    List<CaseTypeCount> purgedCounts =
            retentionCaseRepository.countPurgedByCaseType(
                    PurgeStatus.PURGED,
                    startInstant,
                    endInstant
            );

    List<CaseTypeCount> errorCounts =
            retentionCaseRepository.countErrorsByCaseType(

                    EnumSet.of(
                            PurgeStatus.ERROR_RETRYABLE,
                            PurgeStatus.ERROR_FINAL
                    ),

                    startInstant,
                    endInstant
            );

    for (CaseType type : CaseType.values()) {

        report.setPurgedCount(type, 0L);
        report.setErrorCount(type, 0L);
    }

    purgedCounts.forEach(count ->

            report.setPurgedCount(
                    count.getCaseType(),
                    count.getTotal()
            )
    );

    errorCounts.forEach(count ->

            report.setErrorCount(
                    count.getCaseType(),
                    count.getTotal()
            )
    );

    report.setPurgeEndTime(endTime);

    purgeReportRepository.save(report);

    log.info(
            "Purge report finalized: cycle={}",
            report.getCycleNumber()
    );
}








package com.bnpp.leasing.batchcasepurge.service;

import com.bnpp.leasing.batchcasepurge.domain.CaseType;
import com.bnpp.leasing.batchcasepurge.domain.PurgeCycleEntity;
import com.bnpp.leasing.batchcasepurge.dto.ErrorRatesDTO;
import com.bnpp.leasing.batchcasepurge.dto.PurgeMetricsDTO;

import org.springframework.stereotype.Service;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.util.EnumMap;
import java.util.List;
import java.util.Map;

@Service
public class PurgeReportCalculationService {

    public PurgeMetricsDTO calculatePurgedMetrics(
            List<PurgeCycleEntity> cycles) {

        Map<CaseType, Long> counts =
                new EnumMap<>(CaseType.class);

        for (CaseType type : CaseType.values()) {

            long total = cycles.stream()

                    .mapToLong(cycle ->
                            cycle.getPurgedCount(type)
                    )

                    .sum();

            counts.put(type, total);
        }

        return new PurgeMetricsDTO(counts);
    }

    public PurgeMetricsDTO calculateErrorMetrics(
            List<PurgeCycleEntity> cycles) {

        Map<CaseType, Long> counts =
                new EnumMap<>(CaseType.class);

        for (CaseType type : CaseType.values()) {

            long total = cycles.stream()

                    .mapToLong(cycle ->
                            cycle.getErrorCount(type)
                    )

                    .sum();

            counts.put(type, total);
        }

        return new PurgeMetricsDTO(counts);
    }

    public ErrorRatesDTO calculateErrorRates(

            PurgeMetricsDTO purgedMetrics,

            PurgeMetricsDTO errorMetrics) {

        Map<CaseType, Double> rates =
                new EnumMap<>(CaseType.class);

        for (CaseType type : CaseType.values()) {

            long purged =
                    purgedMetrics.getCount(type);

            long errors =
                    errorMetrics.getCount(type);

            rates.put(
                    type,
                    calculateRate(purged, errors)
            );
        }

        double totalRate = calculateRate(

                purgedMetrics.getTotalRecordCount(),

                errorMetrics.getTotalRecordCount()
        );

        return new ErrorRatesDTO(
                rates,
                totalRate
        );
    }

    public long calculateTotalTreatedRecords(

            PurgeMetricsDTO purgedMetrics,

            PurgeMetricsDTO errorMetrics) {

        return purgedMetrics.getTotalRecordCount()

                + errorMetrics.getTotalRecordCount();
    }

    private double calculateRate(
            long purged,
            long errors) {

        long total = purged + errors;

        if (total == 0) {
            return 0.0;
        }

        return BigDecimal.valueOf(errors)

                .multiply(BigDecimal.valueOf(100))

                .divide(
                        BigDecimal.valueOf(total),
                        2,
                        RoundingMode.HALF_UP
                )

                .doubleValue();
    }
}





private PurgeMetricsDTO mapPurgedMetrics(
        PurgeCycleEntity entity) {

    Map<CaseType, Long> counts =
            new EnumMap<>(CaseType.class);

    for (CaseType type : CaseType.values()) {

        counts.put(
                type,
                entity.getPurgedCount(type)
        );
    }

    return new PurgeMetricsDTO(counts);
}





private PurgeMetricsDTO mapErrorMetrics(
        PurgeCycleEntity entity) {

    Map<CaseType, Long> counts =
            new EnumMap<>(CaseType.class);

    for (CaseType type : CaseType.values()) {

        counts.put(
                type,
                entity.getErrorCount(type)
        );
    }

    return new PurgeMetricsDTO(counts);
}





.purgedMetrics(mapPurgedMetrics(entity))
.errorMetrics(mapErrorMetrics(entity))






private void addMetricsVariables(

        Map<String, Object> variables,

        PurgeMetricsDTO purged,

        PurgeMetricsDTO errors,

        ErrorRatesDTO errorRates) {

    for (CaseType type : CaseType.values()) {

        String suffix = switch (type) {

            case TBC -> "Tbc";

            case PAYOUT_PROPOSAL -> "PayoutProposal";

            case PAYOUT_CONTRACT -> "PayoutContract";

            case CS_CONTRACT -> "CsContract";
        };

        variables.put(
                "purged" + suffix,
                purged.getCount(type)
        );

        variables.put(
                "error" + suffix,
                errors.getCount(type)
        );

        variables.put(
                "errorRate" + suffix,
                errorRates.getRate(type)
        );
    }

    variables.put(
            "totalPurged",
            purged.getTotalRecordCount()
    );

    variables.put(
            "totalErrors",
            errors.getTotalRecordCount()
    );

    variables.put(
            "totalErrorRate",
            errorRates.getTotalErrorRate()
    );

    variables.put(
            "totalTreated",
            purged.getTotalRecordCount()
                    + errors.getTotalRecordCount()
    );
}



private void addCycleMetrics(

        Map<String, Object> variables,

        PurgeReportCycleDTO cycle) {

    PurgeMetricsDTO purged =
            cycle.getPurgedMetrics();

    PurgeMetricsDTO errors =
            cycle.getErrorMetrics();

    variables.put(
            "purgedTbc",
            purged.getCount(CaseType.TBC)
    );

    variables.put(
            "purgedPayoutProposal",
            purged.getCount(CaseType.PAYOUT_PROPOSAL)
    );

    variables.put(
            "purgedPayoutContract",
            purged.getCount(CaseType.PAYOUT_CONTRACT)
    );

    variables.put(
            "purgedCsContract",
            purged.getCount(CaseType.CS_CONTRACT)
    );

    variables.put(
            "errorTbc",
            errors.getCount(CaseType.TBC)
    );

    variables.put(
            "errorPayoutProposal",
            errors.getCount(CaseType.PAYOUT_PROPOSAL)
    );

    variables.put(
            "errorPayoutContract",
            errors.getCount(CaseType.PAYOUT_CONTRACT)
    );

    variables.put(
            "errorCsContract",
            errors.getCount(CaseType.CS_CONTRACT)
    );

    variables.put(
            "totalPurged",
            purged.getTotalRecordCount()
    );

    variables.put(
            "totalErrors",
            errors.getTotalRecordCount()
    );
}


