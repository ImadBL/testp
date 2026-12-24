---
package com.bnpp.leasing.batchcasepurge.service;

import com.bnpp.leasing.batchcasepurge.client.AmxClient;
import com.bnpp.leasing.batchcasepurge.domain.CaseInfo;
import com.bnpp.leasing.batchcasepurge.domain.CaseType;

import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;

import org.springframework.stereotype.Service;

import java.util.List;

@Slf4j
@Service
@RequiredArgsConstructor
public class CaseDiscoveryService {

    private final AmxClient amxClient;
    private final FileImportPersistenceService persistenceService;

    public int discover(
            CaseType caseType,
            String businessReference) {

        validate(caseType, businessReference);

        log.info(
                "Searching AMX cases: type={}, reference={}",
                caseType, businessReference
        );

        List<CaseInfo> cases =
                amxClient.findCasesByBusinessReference(
                        caseType,
                        businessReference
                );

        if (cases == null) {
            throw new IllegalStateException(
                    "AMX response must not be null"
            );
        }

        if (cases.isEmpty()) {
            log.info(
                    "No case found: type={}, reference={}",
                    caseType, businessReference
            );

            return 0;
        }

        int insertedCount = persistenceService.saveCases(
                caseType,
                businessReference,
                cases
        );

        log.info(
                "Discovery completed: type={}, reference={}, "
                        + "found={}, inserted={}",
                caseType,
                businessReference,
                cases.size(),
                insertedCount
        );

        return insertedCount;
    }

    private void validate(
            CaseType caseType,
            String businessReference) {

        if (caseType != CaseType.CS_CONTRACT
                && caseType != CaseType.PAYOUT_CONTRACT) {

            throw new IllegalArgumentException(
                    "Unsupported case type for file discovery: "
                            + caseType
            );
        }

        if (businessReference == null
                || businessReference.isBlank()) {

            throw new IllegalArgumentException(
                    "Business reference must not be blank"
            );
        }
    }
}
