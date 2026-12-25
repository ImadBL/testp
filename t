private void purgeCase(RetentionCase retentionCase) throws Exception {

    String caseReference = retentionCase.getCaseReference();
    String caseId = retentionCase.getCaseId();

    if (!amxClient.exists(caseReference)) {

        log.info(
                "Case already deleted: reference={}",
                caseReference
        );

        return;
    }

    List<String> processIds =
            eventCollectorService.executeQuery(caseId);

    for (String processId : processIds) {

        processService.cancelProcessInstance(processId);

        log.info(
                "Process cancelled: processId={}, caseReference={}",
                processId,
                caseReference
        );
    }

    amxClient.deleteCase(caseReference);

    if (amxClient.exists(caseReference)) {

        throw new IllegalStateException(
                "AMX case deletion not confirmed: "
                        + caseReference
        );
    }
}
