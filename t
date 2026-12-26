public PurgeReportCycleDTO map(
        PurgeCycleEntity entity,
        Integer averageSampleSize) {

    validate(entity, averageSampleSize);

    Duration cycleDuration = Duration.between(
            entity.getPurgeStartTime(),
            entity.getPurgeEndTime()
    );

    PurgeMetricsDTO purgedMetrics = mapPurgedMetrics(entity);
    PurgeMetricsDTO errorMetrics = mapErrorMetrics(entity);

    long treatedTotal = purgedMetrics.getTotalRecordCount()
            + errorMetrics.getTotalRecordCount();

    long sampleExecutionTime = treatedTotal == 0L
            ? 0L
            : (cycleDuration.toMillis() * averageSampleSize)
                / treatedTotal;

    return PurgeReportCycleDTO.builder()
            .cycleNumber(entity.getCycleNumber())
            .cycleStartTimestamp(entity.getPurgeStartTime())
            .cycleEndTimestamp(entity.getPurgeEndTime())
            .cycleDurationValue(cycleDuration)
            .cycleStartDate(dateTimeFormatter.formatDate(
                    entity.getPurgeStartTime()))
            .cycleStartTime(dateTimeFormatter.formatTime(
                    entity.getPurgeStartTime()))
            .cycleEndDate(dateTimeFormatter.formatDate(
                    entity.getPurgeEndTime()))
            .cycleEndTime(dateTimeFormatter.formatTime(
                    entity.getPurgeEndTime()))
            .cycleDuration(durationFormatter.format(cycleDuration))
            .cycleAverageExecutionTimePerSampleSize(sampleExecutionTime)
            .cycleTreatedRecordCount(treatedTotal)
            .cyclePurgedMetrics(purgedMetrics)
            .cycleErrorMetrics(errorMetrics)
            .build();
}
