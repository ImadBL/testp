import java.util.Map;

public final class MetricsVariableBuilder {

    private MetricsVariableBuilder() {
    }

    public static void addMetrics(
            Map<String, Object> variables,
            PurgeMetricsDTO purged,
            PurgeMetricsDTO errors) {

        for (CaseType type : CaseType.values()) {

            String suffix = getSuffix(type);

            variables.put(
                    "purged" + suffix,
                    purged.getCount(type)
            );

            variables.put(
                    "error" + suffix,
                    errors.getCount(type)
            );
        }

        variables.put(
                "purgedTotal",
                purged.getTotalRecordCount()
        );

        variables.put(
                "errorTotal",
                errors.getTotalRecordCount()
        );

        variables.put(
                "totalTreated",
                purged.getTotalRecordCount()
                        + errors.getTotalRecordCount()
        );
    }

    public static void addErrorRates(
            Map<String, Object> variables,
            ErrorRatesDTO errorRates) {

        for (CaseType type : CaseType.values()) {

            variables.put(
                    "errorRate" + getSuffix(type),
                    errorRates.getRate(type)
            );
        }

        variables.put(
                "errorRateTotal",
                errorRates.getTotalErrorRate()
        );
    }

    private static String getSuffix(CaseType type) {

        return switch (type) {

            case TBC -> "Tbc";

            case PAYOUT_PROPOSAL -> "PayoutProposal";

            case PAYOUT_CONTRACT -> "PayoutContract";

            case CS_CONTRACT -> "CsContract";
        };
    }
}


MetricsVariableBuilder.addMetrics(
        variables,
        report.getPurgedMetrics(),
        report.getErrorMetrics()
);

MetricsVariableBuilder.addErrorRates(
        variables,
        report.getErrorRates()
);


MetricsVariableBuilder.addMetrics(
        variables,
        cycle.getCyclePurgedMetrics(),
        cycle.getCycleErrorMetrics()
);



variables.put("purgedPo", ...);
variables.put("purgedCs", ...);
variables.put("purgedTbc", ...);

variables.put("errorPo", ...);
variables.put("errorCs", ...);
variables.put("errorTbc", ...);


<table id="report-results"
       width="100%"
       cellpadding="8"
       cellspacing="0"
       style="border-collapse:collapse;
              font-family:Arial,Helvetica,sans-serif;
              font-size:12px;
              text-align:center;">

    <thead>
        <tr bgcolor="#EEF3F8">
            <th>Result</th>
            <th>Total</th>
            <th>TBC</th>
            <th>Payout Proposal</th>
            <th>Payout Contract</th>
            <th>CS Contract</th>
        </tr>
    </thead>

    <tbody>

        <tr bgcolor="#F4F7F9"
            style="color:#176B4D;font-weight:bold;">

            <td>Purged</td>

            <td>${purgedTotal}</td>
            <td>${purgedTbc}</td>
            <td>${purgedPayoutProposal}</td>
            <td>${purgedPayoutContract}</td>
            <td>${purgedCsContract}</td>

        </tr>

        <tr bgcolor="#FFF3F3"
            style="color:#A83944;">

            <td>Errors</td>

            <td>${errorTotal}</td>
            <td>${errorTbc}</td>
            <td>${errorPayoutProposal}</td>
            <td>${errorPayoutContract}</td>
            <td>${errorCsContract}</td>

        </tr>

        <tr bgcolor="#F8F9FB">

            <td>Error rate</td>

            <td>${errorRateTotal}%</td>
            <td>${errorRateTbc}%</td>
            <td>${errorRatePayoutProposal}%</td>
            <td>${errorRatePayoutContract}%</td>
            <td>${errorRateCsContract}%</td>

        </tr>

    </tbody>

</table>




<table width="100%"
       cellpadding="6"
       cellspacing="0"
       style="border-collapse:collapse;
              font-family:Arial,Helvetica,sans-serif;
              font-size:12px;
              text-align:center;">

    <thead>
        <tr bgcolor="#EEF3F8">
            <th>Case type</th>
            <th>Purged</th>
            <th>Errors</th>
        </tr>
    </thead>

    <tbody>

        <tr>
            <td>TBC</td>
            <td>${purgedTbc}</td>
            <td>${errorTbc}</td>
        </tr>

        <tr bgcolor="#F8F9FB">
            <td>Payout Proposal</td>
            <td>${purgedPayoutProposal}</td>
            <td>${errorPayoutProposal}</td>
        </tr>

        <tr>
            <td>Payout Contract</td>
            <td>${purgedPayoutContract}</td>
            <td>${errorPayoutContract}</td>
        </tr>

        <tr bgcolor="#F8F9FB">
            <td>CS Contract</td>
            <td>${purgedCsContract}</td>
            <td>${errorCsContract}</td>
        </tr>

        <tr bgcolor="#EEF3F8"
            style="font-weight:bold;">

            <td>Total</td>
            <td>${purgedTotal}</td>
            <td>${errorTotal}</td>

        </tr>

    </tbody>

</table>





PurgeMetricsDTO purgedMetrics =
        calculationService.calculatePurgedMetrics(cycles);

PurgeMetricsDTO errorMetrics =
        calculationService.calculateErrorMetrics(cycles);

ErrorRatesDTO errorRates =
        calculationService.calculateErrorRates(
                purgedMetrics,
                errorMetrics
        );

long totalTreatedRecordCount =
        calculationService.calculateTotalTreatedRecords(
                purgedMetrics,
                errorMetrics
        );



        .purgedMetrics(purgedMetrics)
.errorMetrics(errorMetrics)
.errorRates(errorRates)
.totalTreatedRecordCount(totalTreatedRecordCount)


List<PurgeCycleEntity>
findAllByPurgeStartTimeGreaterThanEqualAndPurgeStartTimeLessThanAndPurgeEndTimeIsNotNullOrderByCycleNumberAsc(
        LocalDateTime start,
        LocalDateTime end
);









@Transactional(readOnly = true)
public List<PurgeCycleEntity> getPurgeReportsByDate(
        LocalDate reportDate) {

    LocalDateTimeDTO window =
            purgeCycleService.getWindowForBusinessDate(
                    reportDate
            );

    return purgeReportRepository
            .findAllByPurgeStartTimeGreaterThanEqualAndPurgeStartTimeLessThanAndPurgeEndTimeIsNotNullOrderByCycleNumberAsc(
                    window.getStartDateTime(),
                    window.getEndDateTime()
            );
}











