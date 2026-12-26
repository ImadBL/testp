@Service
@RequiredArgsConstructor
@Slf4j
public class AmxClientImpl implements AmxClient {

    private final BusinessDataServices tibcoCaseService;
    private final CaseDataMapper caseDataMapper;
    private final CaseService caseService;

    // =====================================================
    // AUTOMATIC CASE DISCOVERY
    // =====================================================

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

        if (limit <= 0 || purgeAfterMonth <= 0) {
            throw new IllegalArgumentException(
                    "Invalid discovery parameters"
            );
        }

        String query = switch (caseType) {

            case TBC ->
                    buildTbcCriteria(purgeAfterMonth);

            case PAYOUT_PROPOSAL ->
                    buildPayoutProposalCriteria(purgeAfterMonth);

            default ->
                    throw new IllegalArgumentException(
                            "Unsupported case type: " + caseType
                    );
        };

        return searchCases(
                caseType,
                query,
                0,
                limit
        );
    }

    // =====================================================
    // FILE-BASED CASE DISCOVERY
    // =====================================================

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

        String query = buildFileCaseCriteria(
                caseType,
                businessReference.strip()
        );

        return searchAllCases(caseType, query);
    }

    // =====================================================
    // COMMON AMX SEARCH
    // =====================================================

    private List<CaseInfo> searchCases(
            CaseType caseType,
            String query,
            int offset,
            int limit) {

        CaseEnum amxCaseType = resolveAmxCaseType(caseType);

        log.info(
                "Searching AMX cases: type={}, offset={}, limit={}",
                caseType,
                offset,
                limit
        );

        FindCaseByCriteriaRequest request =
                caseDataMapper.requestToFindCaseByCriteriaRequest(
                        amxCaseType.getType(),
                        amxCaseType.getVersion(),
                        offset,
                        limit,
                        query
                );

        try {

            SearchResults result =
                    tibcoCaseService.findCaseByCriteria(request);

            return toCaseInfos(result, caseType);

        } catch (Exception exception) {

            throw new IllegalStateException(
                    "Unable to search AMX cases: " + caseType,
                    exception
            );
        }
    }

    private List<CaseInfo> searchAllCases(
            CaseType caseType,
            String query) {

        // Implement after validating the AMX pagination contract.
        // Never return a partial result as a complete import.

        throw new UnsupportedOperationException(
                "AMX pagination not configured for: " + caseType
        );
    }

    // =====================================================
    // SEARCH CRITERIA
    // =====================================================

    private String buildTbcCriteria(
            int purgeAfterMonth) {

        // Restore the existing validated TBC query expression.

        throw new UnsupportedOperationException(
                "TBC query expression must be configured"
        );
    }

    private String buildPayoutProposalCriteria(
            int purgeAfterMonth) {

        // Same retention period as TBC.
        // Add the validated business status criteria.

        throw new UnsupportedOperationException(
                "Payout Proposal AMX criteria not configured"
        );
    }

    private String buildFileCaseCriteria(
            CaseType caseType,
            String businessReference) {

        return switch (caseType) {

            case CS_CONTRACT ->
                    throw new UnsupportedOperationException(
                            "CS Contract AMX criteria not configured"
                    );

            case PAYOUT_CONTRACT ->
                    throw new UnsupportedOperationException(
                            "Payout Contract AMX criteria not configured"
                    );

            default ->
                    throw new IllegalArgumentException(
                            "Unsupported file-based case type: "
                                    + caseType
                    );
        };
    }

    // =====================================================
    // DATE MANAGEMENT
    // =====================================================

    private String calculateLimitDate(
            int purgeAfterMonth) {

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

    // =====================================================
    // AMX CASE MAPPING
    // =====================================================

    private List<CaseInfo> toCaseInfos(
            SearchResults result,
            CaseType caseType) {

        List<Map<String, String>> cases =
                extractCases(result);

        return cases.stream()

                .map(data -> new CaseInfo(

                        data.get("caseReference"),

                        data.get("caseIdentifier"),

                        data.get("caseStatus"),

                        caseType,

                        data.get("country")
                ))

                .toList();
    }

    private List<Map<String, String>> extractCases(
            SearchResults result) {

        if (result == null) {

            throw new IllegalStateException(
                    "AMX returned a null search result"
            );
        }

        List<String> caseReferences =
                result.getCaseReference();

        if (caseReferences == null) {

            throw new IllegalStateException(
                    "AMX returned null case references"
            );
        }

        if (caseReferences.isEmpty()) {
            return List.of();
        }

        List<Map<String, String>> summaries =
                getCasesSummaries(caseReferences);

        Set<String> returnedReferences =
                summaries.stream()

                        .map(data -> data.get("caseReference"))

                        .collect(Collectors.toSet());

        if (!returnedReferences.equals(
                new HashSet<>(caseReferences))) {

            throw new IllegalStateException(
                    "AMX returned incomplete case summaries"
            );
        }

        return summaries;
    }

    @SneakyThrows
    public List<Map<String, String>> getCasesSummaries(
            List<String> caseReferences) {

        if (caseReferences == null
                || caseReferences.isEmpty()) {

            return List.of();
        }

        GetCaseSummaryRequestType request =
                new GetCaseSummaryRequestType();

        request.setIncludeLabelAndType(Boolean.FALSE);

        request.getCaseReference()
                .addAll(caseReferences);

        GetCaseSummaryResponseType response =
                tibcoCaseService.getCaseSummary(request);

        if (response == null
                || response.getCaseReferenceDetails() == null) {

            throw new IllegalStateException(
                    "AMX returned an invalid case summary response"
            );
        }

        return response.getCaseReferenceDetails()
                .stream()
                .map(AmxClientImpl::caseReferenceWithSummaryDetailsTypeToMap)
                .toList();
    }

    private static Map<String, String>
    caseReferenceWithSummaryDetailsTypeToMap(
            CaseReferenceWithSummaryDetailsType summary) {

        Map<String, String> details = new HashMap<>();

        summary.getDetails().forEach(
                detail -> details.put(
                        detail.getName(),
                        detail.getValue()
                )
        );

        details.put(
                "caseReference",
                summary.getCaseReference()
        );

        return details;
    }

    // =====================================================
    // CASE EXISTENCE
    // =====================================================

    @Override
    public boolean exists(
            CaseType caseType,
            String caseReference) {

        validateCaseReference(caseReference);

        CaseEnum amxCaseType =
                resolveAmxCaseType(caseType);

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

    // =====================================================
    // CASE DELETION
    // =====================================================

    @Override
    public void deleteCase(String caseReference) {

        validateCaseReference(caseReference);

        DeleteCaseByRefRequest request =
                new DeleteCaseByRefRequest();

        request.getCaseReference()
                .add(caseReference);

        try {

            tibcoCaseService.deleteCaseByRef(request);

        } catch (Exception exception) {

            throw new IllegalStateException(
                    "Unable to delete AMX case: "
                            + caseReference,
                    exception
            );
        }
    }

    // =====================================================
    // AMX CASE TYPE RESOLUTION
    // =====================================================

    private CaseEnum resolveAmxCaseType(
            CaseType caseType) {

        if (caseType == null) {

            throw new IllegalArgumentException(
                    "Case type must not be null"
            );
        }

        return switch (caseType) {

            case TBC ->
                    CaseEnum.TOCOMPLETE;

            case PAYOUT_PROPOSAL,
                 PAYOUT_CONTRACT,
                 CS_CONTRACT ->

                    throw new UnsupportedOperationException(
                            "AMX case type not configured: "
                                    + caseType
                    );
        };
    }

    private void validateCaseReference(
            String caseReference) {

        if (caseReference == null
                || caseReference.isBlank()) {

            throw new IllegalArgumentException(
                    "Case reference must not be empty"
            );
        }
    }
}


public interface AmxClient {

    List<CaseInfo> findEligibleCases(
            CaseType caseType,
            int limit,
            int purgeAfterMonth
    );

    List<CaseInfo> findCasesByBusinessReference(
            CaseType caseType,
            String businessReference
    );

    boolean exists(
            CaseType caseType,
            String caseReference
    );

    void deleteCase(
            String caseReference
    );
}
