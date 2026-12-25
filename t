---
package com.bnpp.leasing.batchcasepurge.domain;

public enum CaseType {

    TBC,
    PAYOUT_PROPOSAL,
    PAYOUT_CONTRACT,
    CS_CONTRACT;

    public boolean requiresArchive() {
        return this == PAYOUT_CONTRACT
                || this == CS_CONTRACT;
    }

    public boolean isAutomatic() {
        return this == TBC
                || this == PAYOUT_PROPOSAL;
    }

    public boolean isFileBased() {
        return requiresArchive();
    }
}

package com.bnpp.leasing.batchcasepurge.config;

import org.springframework.boot.context.properties.ConfigurationProperties;
import com.bnpp.leasing.batchcasepurge.domain.ImportAdmissionMode;

@ConfigurationProperties(prefix = "retention.import")
public record ImportProperties(
        ImportAdmissionMode admissionMode,
        int maxActiveCases,
        int maxFilesPerRun
) {

    public ImportProperties {
        admissionMode = admissionMode == null
                ? ImportAdmissionMode.BLOCK_UNTIL_EMPTY
                : admissionMode;

        maxActiveCases = Math.max(maxActiveCases, 0);
        maxFilesPerRun = Math.max(maxFilesPerRun, 1);
    }
}

package com.bnpp.leasing.batchcasepurge.service;

import com.bnpp.leasing.batchcasepurge.config.ImportProperties;
import com.bnpp.leasing.batchcasepurge.domain.CaseType;
import com.bnpp.leasing.batchcasepurge.domain.PurgeStatus;
import com.bnpp.leasing.batchcasepurge.repository.RetentionCaseRepository;

import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Service;

import java.util.EnumSet;
import java.util.Set;

@Service
@RequiredArgsConstructor
public class ImportAdmissionService {

    private static final Set<CaseType> FILE_SOURCE_TYPES =
            EnumSet.of(
                    CaseType.CS_CONTRACT,
                    CaseType.PAYOUT_CONTRACT
            );

    private static final Set<PurgeStatus> ACTIVE_PURGE_STATUSES =
            EnumSet.of(
                    PurgeStatus.BLOCKED,
                    PurgeStatus.READY,
                    PurgeStatus.IN_PROGRESS,
                    PurgeStatus.ERROR_RETRYABLE
            );

    private final RetentionCaseRepository caseRepository;
    private final ImportProperties properties;

    public ImportAdmissionDecision evaluate() {

        ImportBacklog backlog = calculateBacklog();

        return switch (properties.admissionMode()) {

            case BLOCK_UNTIL_EMPTY ->
                    evaluateEmptyBacklog(backlog);

            case MAX_BACKLOG ->
                    evaluateMaximumBacklog(backlog);

            case ALWAYS_ALLOW ->
                    ImportAdmissionDecision.allowed(backlog);
        };
    }

    private ImportAdmissionDecision evaluateEmptyBacklog(
            ImportBacklog backlog) {

        if (backlog.isEmpty()) {
            return ImportAdmissionDecision.allowed(backlog);
        }

        return ImportAdmissionDecision.blocked(
                backlog,
                "Previous cases are still being processed"
        );
    }

    private ImportAdmissionDecision evaluateMaximumBacklog(
            ImportBacklog backlog) {

        if (backlog.activeCases() >= properties.maxActiveCases()) {

            return ImportAdmissionDecision.blocked(
                    backlog,
                    "Maximum active cases reached"
            );
        }

        return ImportAdmissionDecision.allowed(backlog);
    }

    private ImportBacklog calculateBacklog() {

        long activeCases =
                caseRepository.countByCaseTypeInAndPurgeStatusIn(
                        FILE_SOURCE_TYPES,
                        ACTIVE_PURGE_STATUSES
                );

        return new ImportBacklog(activeCases);
    }

    public record ImportBacklog(long activeCases) {

        public boolean isEmpty() {
            return activeCases == 0;
        }
    }

    public record ImportAdmissionDecision(
            boolean allowed,
            ImportBacklog backlog,
            String reason
    ) {

        public static ImportAdmissionDecision allowed(
                ImportBacklog backlog) {

            return new ImportAdmissionDecision(
                    true,
                    backlog,
                    null
            );
        }

        public static ImportAdmissionDecision blocked(
                ImportBacklog backlog,
                String reason) {

            return new ImportAdmissionDecision(
                    false,
                    backlog,
                    reason
            );
        }
    }
}

package com.bnpp.leasing.batchcasepurge.domain;

public enum ImportAdmissionMode {

    BLOCK_UNTIL_EMPTY,
    MAX_BACKLOG,
    ALWAYS_ALLOW
}

package com.bnpp.leasing.batchcasepurge.service;

import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;

import java.time.Clock;
import java.time.LocalTime;
import java.time.ZoneId;

@Service
public class ProcessingWindowService {

    private final boolean enabled;
    private final LocalTime start;
    private final LocalTime stopTakingNewWork;
    private final ZoneId zone;
    private final Clock clock;

    public ProcessingWindowService(
            @Value("${retention.window.enabled:true}")
            boolean enabled,

            @Value("${retention.window.start:18:00}")
            String start,

            @Value("${retention.window.stop-new-work:01:45}")
            String stopTakingNewWork,

            @Value("${retention.window.zone:Europe/Paris}")
            String zone,

            Clock clock) {

        this.enabled = enabled;
        this.start = LocalTime.parse(start);
        this.stopTakingNewWork =
                LocalTime.parse(stopTakingNewWork);
        this.zone = ZoneId.of(zone);
        this.clock = clock;
    }

    public boolean canTakeNewWork() {

        if (!enabled) {
            return true;
        }

        LocalTime now =
                LocalTime.now(clock.withZone(zone));

        return isInsideWindow(now);
    }

    private boolean isInsideWindow(LocalTime now) {

        if (start.equals(stopTakingNewWork)) {
            return false;
        }

        if (start.isBefore(stopTakingNewWork)) {

            return !now.isBefore(start)
                    && now.isBefore(stopTakingNewWork);
        }

        return !now.isBefore(start)
                || now.isBefore(stopTakingNewWork);
    }
}

package com.bnpp.leasing.batchcasepurge.client;

import com.bnpp.leasing.batchcasepurge.domain.CaseInfo;
import com.bnpp.leasing.batchcasepurge.domain.CaseType;

import java.util.List;

public interface AmxClient {

    List<CaseInfo> findCasesByBusinessReference(
            CaseType caseType,
            String businessReference
    );

    List<CaseInfo> findEligibleCases(
            CaseType caseType,
            int limit,
            int purgeAfterMonth
    );

    boolean exists(String caseReference);

    void deleteCase(String caseReference);
}

package com.bnpp.leasing.batchcasepurge.service;

import com.bnpp.leasing.batchcasepurge.client.AmxClient;
import com.bnpp.leasing.batchcasepurge.domain.CaseInfo;
import com.bnpp.leasing.batchcasepurge.domain.CaseType;
import com.bnpp.leasing.batchcasepurge.domain.PurgeStatus;
import com.bnpp.leasing.batchcasepurge.domain.RetentionCase;
import com.bnpp.leasing.batchcasepurge.repository.RetentionCaseRepository;

import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;

import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.Instant;
import java.util.List;

@Slf4j
@Service
@RequiredArgsConstructor
public class TbcDiscoveryService {

    private final AmxClient amxClient;
    private final RetentionCaseRepository repository;
    private final CountryService countryService;

    @Transactional
    public int discover(
            CaseType caseType,
            int maxCases,
            int purgeAfterMonth) {

        if (caseType == null || !caseType.isAutomatic()) {

            throw new IllegalArgumentException(
                    "Unsupported automatic case type: " + caseType
            );
        }

        if (maxCases <= 0) {
            return 0;
        }

        List<CaseInfo> cases = amxClient.findEligibleCases(
                caseType,
                maxCases,
                purgeAfterMonth
        );

        if (cases == null) {
            throw new IllegalStateException(
                    "Invalid AMX response"
            );
        }

        int discovered = 0;

        for (CaseInfo info : cases) {

            if (info.caseReference() == null
                    || info.caseReference().isBlank()) {

                throw new IllegalStateException(
                        "Missing AMX case reference"
                );
            }

            if (repository.existsByCaseTypeAndCaseReference(
                    caseType,
                    info.caseReference())) {

                continue;
            }

            Instant now = Instant.now();

            RetentionCase retentionCase =
                    RetentionCase.builder()
                            .caseType(caseType)
                            .caseReference(info.caseReference())
                            .caseId(info.caseIdentifier())
                            .caseStatus(info.caseStatus())
                            .country(
                                    countryService.findByCode(
                                            info.country()
                                    )
                            )
                            .eligible(true)
                            .archiveCase(null)
                            .purgeStatus(PurgeStatus.READY)
                            .purgeAttemptCount(0)
                            .createdAt(now)
                            .updatedAt(now)
                            .build();

            repository.save(retentionCase);

            discovered++;
        }

        log.info(
                "Automatic discovery completed: type={}, discovered={}",
                caseType,
                discovered
        );

        return discovered;
    }
}

retention:

  window:
    enabled: true
    start: "18:00"
    stop-new-work: "01:45"
    zone: Europe/Paris

  import:
    admission-mode: MAX_BACKLOG
    max-active-cases: 500
    max-files-per-run: 50

  tbc:
    max-cases-per-search: 50
    purge-after-month: 18

    
