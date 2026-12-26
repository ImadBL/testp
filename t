public PurgeMetricsDTO calculatePurgedMetrics(
        List<PurgeReportCycleDTO> cycles) {

    Map<CaseType, Long> counts =
            new EnumMap<>(CaseType.class);

    for (CaseType type : CaseType.values()) {

        long total = cycles.stream()
                .mapToLong(cycle ->
                        cycle.getCyclePurgedMetrics()
                                .getCount(type))
                .sum();

        counts.put(type, total);
    }

    return new PurgeMetricsDTO(counts);
}

public PurgeMetricsDTO calculateErrorMetrics(
        List<PurgeReportCycleDTO> cycles) {

    Map<CaseType, Long> counts =
            new EnumMap<>(CaseType.class);

    for (CaseType type : CaseType.values()) {

        long total = cycles.stream()
                .mapToLong(cycle ->
                        cycle.getCycleErrorMetrics()
                                .getCount(type))
                .sum();

        counts.put(type, total);
    }

    return new PurgeMetricsDTO(counts);
}


public BatchPurgeExecutionReportDTO buildBatchReportDto(
        String reportTitle,
        Integer averageSampleSize,
        List<PurgeReportCycleDTO> cycles) {

    PurgeMetricsDTO purgedMetrics =
            calculatePurgedMetrics(cycles);

    PurgeMetricsDTO errorMetrics =
            calculateErrorMetrics(cycles);

    ErrorRatesDTO errorRates =
            calculateErrorRates(
                    purgedMetrics,
                    errorMetrics
            );

    long totalTreatedRecordCount =
            calculateTotalTreatedRecords(
                    purgedMetrics,
                    errorMetrics
            );

    Duration totalDuration = cycles.stream()
            .map(PurgeReportCycleDTO::getCycleDurationValue)
            .reduce(Duration.ZERO, Duration::plus);

    long averageExecutionTimePerSampleSize =
            totalTreatedRecordCount == 0L
                    ? 0L
                    : (totalDuration.toMillis() * averageSampleSize)
                        / totalTreatedRecordCount;

    double casesPerMinute = totalDuration.isZero()
            ? 0.0
            : totalTreatedRecordCount * 60_000.0
                / totalDuration.toMillis();

    return BatchPurgeExecutionReportDTO.builder()
            .reportTitle(reportTitle)
            .averageSampleSize(averageSampleSize)
            .cycleCount(cycles.size())
            .cycles(cycles)
            .purgedMetrics(purgedMetrics)
            .errorMetrics(errorMetrics)
            .errorRates(errorRates)
            .totalTreatedRecordCount(totalTreatedRecordCount)
            .averageExecutionTimePerSampleSize(
                    averageExecutionTimePerSampleSize)
            .casesPerMinute(casesPerMinute)
            .build();
}
