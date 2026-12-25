----


package com.bnpp.leasing.batchcasepurge.scheduler;

import com.bnpp.leasing.batchcasepurge.service.ProcessingWindowService;

import lombok.extern.slf4j.Slf4j;

import org.springframework.batch.core.job.Job;
import org.springframework.batch.core.job.JobExecution;
import org.springframework.batch.core.job.parameters.JobParametersBuilder;
import org.springframework.batch.core.launch.JobLauncher;
import org.springframework.batch.core.BatchStatus;

import org.springframework.beans.factory.annotation.Qualifier;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;

import java.util.UUID;
import java.util.concurrent.atomic.AtomicBoolean;

@Slf4j
@Component
public class BatchScheduler {

    private final JobLauncher jobLauncher;
    private final ProcessingWindowService windowService;

    private final Job fileImportJob;
    private final Job archiveJob;
    private final Job filePurgeJob;
    private final Job tbcJob;

    private final Job purgeReportInitJob;
    private final Job purgeReportFinalizeJob;
    private final Job purgeNotificationJob;

    private final AtomicBoolean importRunning =
            new AtomicBoolean(false);

    private final AtomicBoolean archiveRunning =
            new AtomicBoolean(false);

    private final AtomicBoolean purgeRunning =
            new AtomicBoolean(false);

    private final AtomicBoolean notificationRunning =
            new AtomicBoolean(false);

    public BatchScheduler(

            JobLauncher jobLauncher,
            ProcessingWindowService windowService,

            @Qualifier("fileImportJob")
            Job fileImportJob,

            @Qualifier("archiveJob")
            Job archiveJob,

            @Qualifier("filePurgeJob")
            Job filePurgeJob,

            @Qualifier("tbcJob")
            Job tbcJob,

            @Qualifier("purgeReportInitJob")
            Job purgeReportInitJob,

            @Qualifier("purgeReportFinalizeJob")
            Job purgeReportFinalizeJob,

            @Qualifier("purgeNotificationJob")
            Job purgeNotificationJob) {

        this.jobLauncher = jobLauncher;
        this.windowService = windowService;

        this.fileImportJob = fileImportJob;
        this.archiveJob = archiveJob;
        this.filePurgeJob = filePurgeJob;
        this.tbcJob = tbcJob;

        this.purgeReportInitJob = purgeReportInitJob;
        this.purgeReportFinalizeJob = purgeReportFinalizeJob;
        this.purgeNotificationJob = purgeNotificationJob;
    }

    @Scheduled(
            cron = "${retention.cron.file-import}",
            zone = "${retention.window.zone:Europe/Paris}"
    )
    public void runFileImport() {

        executeScheduledJob(
                fileImportJob,
                importRunning,
                true
        );
    }

    @Scheduled(
            cron = "${retention.cron.archive}",
            zone = "${retention.window.zone:Europe/Paris}"
    )
    public void runArchive() {

        executeScheduledJob(
                archiveJob,
                archiveRunning,
                true
        );
    }

    @Scheduled(
            cron = "${retention.cron.purge-cycle}",
            zone = "${retention.window.zone:Europe/Paris}"
    )
    public void runPurgeCycle() {

        if (!windowService.canTakeNewWork()) {
            return;
        }

        if (!purgeRunning.compareAndSet(false, true)) {

            log.info("Purge cycle already running");

            return;
        }

        String cycleId = UUID.randomUUID().toString();

        boolean reportInitialized = false;

        try {

            log.info(
                    "Starting purge cycle: {}",
                    cycleId
            );

            runJob(
                    purgeReportInitJob,
                    cycleId
            );

            reportInitialized = true;

            if (windowService.canTakeNewWork()) {

                runPurgeJob(
                        filePurgeJob,
                        cycleId
                );
            }

            if (windowService.canTakeNewWork()) {

                runPurgeJob(
                        tbcJob,
                        cycleId
                );
            }

        } catch (Exception exception) {

            log.error(
                    "Purge cycle failed: {}",
                    cycleId,
                    exception
            );

        } finally {

            try {

                if (reportInitialized) {

                    runJob(
                            purgeReportFinalizeJob,
                            cycleId
                    );
                }

            } catch (Exception exception) {

                log.error(
                        "Unable to finalize purge report: {}",
                        cycleId,
                        exception
                );

            } finally {

                purgeRunning.set(false);
            }
        }
    }

    @Scheduled(
            cron = "${retention.cron.purge-notification}",
            zone = "${retention.window.zone:Europe/Paris}"
    )
    public void runPurgeNotification() {

        executeScheduledJob(
                purgeNotificationJob,
                notificationRunning,
                false
        );
    }

    private void runPurgeJob(
            Job job,
            String cycleId) {

        try {

            runJob(job, cycleId);

        } catch (Exception exception) {

            log.error(
                    "Purge job failed: job={}, cycle={}",
                    job.getName(),
                    cycleId,
                    exception
            );
        }
    }

    private void executeScheduledJob(
            Job job,
            AtomicBoolean running,
            boolean requiresProcessingWindow) {

        if (requiresProcessingWindow
                && !windowService.canTakeNewWork()) {

            return;
        }

        if (!running.compareAndSet(false, true)) {

            log.info(
                    "Job already running: {}",
                    job.getName()
            );

            return;
        }

        try {

            runJob(
                    job,
                    UUID.randomUUID().toString()
            );

        } catch (Exception exception) {

            log.error(
                    "Scheduled job failed: {}",
                    job.getName(),
                    exception
            );

        } finally {

            running.set(false);
        }
    }

    private void runJob(
            Job job,
            String executionId) throws Exception {

        var parameters = new JobParametersBuilder()

                .addString(
                        "executionId",
                        executionId
                )

                .addLong(
                        "timestamp",
                        System.currentTimeMillis()
                )

                .toJobParameters();

        JobExecution execution =
                jobLauncher.run(job, parameters);

        log.info(
                "Job execution: name={}, id={}, status={}",
                job.getName(),
                execution.getId(),
                execution.getStatus()
        );

        if (execution.getStatus() != BatchStatus.COMPLETED) {

            throw new IllegalStateException(
                    "Job did not complete successfully: "
                            + job.getName()
                            + ", status="
                            + execution.getStatus()
            );
        }
    }
}



package com.bnpp.leasing.batchcasepurge.config;

import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;

import org.springframework.scheduling.annotation.EnableScheduling;
import org.springframework.scheduling.concurrent.ThreadPoolTaskScheduler;

@Configuration
@EnableScheduling
public class SchedulingConfiguration {

    @Bean
    public ThreadPoolTaskScheduler taskScheduler() {

        ThreadPoolTaskScheduler scheduler =
                new ThreadPoolTaskScheduler();

        scheduler.setPoolSize(4);

        scheduler.setThreadNamePrefix(
                "retention-scheduler-"
        );

        scheduler.setWaitForTasksToCompleteOnShutdown(
                true
        );

        scheduler.setAwaitTerminationSeconds(60);

        return scheduler;
    }
}


package com.bnpp.leasing.batchcasepurge.config;

import org.springframework.boot.context.properties.ConfigurationProperties;

import java.time.LocalTime;
import java.time.ZoneId;

@ConfigurationProperties(prefix = "retention.window")
public record PurgeWindowProperties(

        boolean enabled,

        LocalTime start,

        LocalTime stopNewWork,

        ZoneId zone

) {
}



package com.bnpp.leasing.batchcasepurge.service;

import com.bnpp.leasing.batchcasepurge.config.PurgeWindowProperties;
import com.bnpp.leasing.batchcasepurge.dto.LocalDateTimeDTO;

import lombok.RequiredArgsConstructor;

import org.springframework.stereotype.Service;

import java.time.Clock;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.LocalTime;

@Service
@RequiredArgsConstructor
public class PurgeCycleService {

    private final PurgeWindowProperties properties;
    private final Clock clock;

    public LocalDate getCurrentBusinessDate() {

        LocalDateTime now = LocalDateTime.now(
                clock.withZone(properties.zone())
        );

        return getBusinessDate(now);
    }

    public LocalDate getBusinessDate(
            LocalDateTime executionDateTime) {

        LocalDate date =
                executionDateTime.toLocalDate();

        LocalTime time =
                executionDateTime.toLocalTime();

        LocalTime start =
                properties.start();

        LocalTime end =
                properties.stopNewWork();

        boolean crossesMidnight =
                start.isAfter(end);

        if (crossesMidnight && time.isBefore(end)) {

            return date.minusDays(1);
        }

        return date;
    }

    public LocalDateTimeDTO getPurgeWindowDateTime(
            LocalDateTime executionDateTime) {

        LocalDate businessDate =
                getBusinessDate(executionDateTime);

        return getWindowForBusinessDate(
                businessDate
        );
    }

    public LocalDateTimeDTO getWindowForBusinessDate(
            LocalDate businessDate) {

        LocalTime start =
                properties.start();

        LocalTime end =
                properties.stopNewWork();

        if (start.equals(end)) {

            throw new IllegalStateException(
                    "Invalid purge window: start equals end"
            );
        }

        LocalDateTime windowStart =
                businessDate.atTime(start);

        LocalDateTime windowEnd =
                start.isAfter(end)

                        ? businessDate
                                .plusDays(1)
                                .atTime(end)

                        : businessDate.atTime(end);

        return new LocalDateTimeDTO(
                windowStart,
                windowEnd
        );
    }
}










retention:

  window:
    enabled: true
    start: "18:00"
    stop-new-work: "01:45"
    zone: Europe/Paris

  cron:

    file-import: "0 0/10 18-23,0-1 * * *"

    archive: "0 5/10 18-23,0-1 * * *"

    purge-cycle: "0 0/15 18-23,0-1 * * *"

    purge-notification: "0 0 3 * * *"

  archive:
    max-cases: 50
    max-retries: 3

  purge:
    page-size: 50
    max-attempts: 3

  tbc:
    max-cases-per-search: 50
    purge-after-month: 18




    




