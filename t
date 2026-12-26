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



