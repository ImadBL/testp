--
package com.bnpp.leasing.batchcasepurge.service;

import com.bnpp.leasing.batchcasepurge.config.ImportProperties;
import com.bnpp.leasing.batchcasepurge.domain.*;
import com.bnpp.leasing.batchcasepurge.repository.RetentionImportRepository;

import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;

import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;

import java.io.IOException;
import java.io.InputStream;
import java.nio.file.*;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.HexFormat;
import java.util.List;
import java.util.Locale;
import java.util.Optional;

@Slf4j
@Service
@RequiredArgsConstructor
public class FileImportService {

    private final RetentionImportRepository importRepository;
    private final FileImportPersistenceService persistenceService;
    private final CaseDiscoveryService discoveryService;
    private final ImportAdmissionService admissionService;
    private final ProcessingWindowService windowService;
    private final ImportProperties properties;

    @Value("${retention.import.input-dir}")
    private String inputDirectory;

    @Value("${retention.import.work-dir}")
    private String workDirectory;

    @Value("${retention.import.done-dir}")
    private String doneDirectory;

    @Value("${retention.import.reject-dir}")
    private String rejectDirectory;

    public void importFiles() {

        try {

            initializeDirectories();

            int processed = resumeWorkFiles();

            if (!listFiles(Path.of(workDirectory)).isEmpty()) {
                return;
            }

            if (processed >= properties.maxFilesPerRun()) {
                return;
            }

            for (Path inputFile : listFiles(Path.of(inputDirectory))) {

                if (!windowService.canTakeNewWork()) {
                    break;
                }

                if (processed >= properties.maxFilesPerRun()) {
                    break;
                }

                var decision = admissionService.evaluate();

                if (!decision.allowed()) {

                    log.info(
                            "Import admission refused: {}",
                            decision.reason()
                    );

                    break;
                }

                Path workFile = moveFile(
                        inputFile,
                        Path.of(workDirectory)
                );

                processFile(workFile);

                processed++;

                // Prioritize unfinished files.
                if (Files.exists(workFile)) {
                    break;
                }
            }

        } catch (Exception exception) {

            log.error("File import execution failed", exception);

            throw new IllegalStateException(
                    "File import execution failed",
                    exception
            );
        }
    }

    private int resumeWorkFiles() throws IOException {

        int processed = 0;

        for (Path workFile : listFiles(Path.of(workDirectory))) {

            if (!windowService.canTakeNewWork()) {
                break;
            }

            if (processed >= properties.maxFilesPerRun()) {
                break;
            }

            log.info("Resuming file: {}", workFile.getFileName());

            processFile(workFile);

            processed++;
        }

        return processed;
    }

    private void processFile(Path workFile) {

        RetentionImport retentionImport = null;

        try {

            String fileName = workFile.getFileName().toString();

            CaseType caseType = resolveCaseType(fileName);

            String checksum = calculateChecksum(workFile);

            Optional<RetentionImport> existingImport =
                    importRepository.findByChecksum(checksum);

            if (existingImport.isPresent()) {

                retentionImport = existingImport.get();

                if (handleExistingImport(retentionImport, workFile)) {
                    return;
                }

            } else {

                retentionImport = persistenceService.startImport(
                        fileName,
                        checksum,
                        caseType,
                        workFile.toString()
                );
            }

            List<String> references = readReferences(workFile);

            int processedLines = 0;
            int insertedCases = 0;

            for (String reference : references) {

                if (!windowService.canTakeNewWork()) {

                    log.info(
                            "Import suspended: file={}",
                            fileName
                    );

                    return;
                }

                insertedCases += discoveryService.discover(
                        caseType,
                        reference
                );

                processedLines++;
            }

            persistenceService.completeImport(
                    retentionImport.getId(),
                    references.size(),
                    processedLines,
                    0
            );

            log.info(
                    "Import completed: file={}, references={}, newCases={}",
                    fileName,
                    processedLines,
                    insertedCases
            );

            finalizeImport(retentionImport.getId(), workFile);

        } catch (InvalidImportFileException exception) {

            rejectFile(
                    retentionImport,
                    workFile,
                    exception
            );

        } catch (Exception exception) {

            log.error(
                    "Technical import error. File remains in WORK: {}",
                    workFile,
                    exception
            );

            if (retentionImport != null) {

                persistenceService.markRetryableError(
                        retentionImport.getId(),
                        exception.getMessage()
                );
            }
        }
    }

    private boolean handleExistingImport(
            RetentionImport retentionImport,
            Path workFile) throws IOException {

        if (retentionImport.getCaseType()
                != resolveCaseType(workFile.getFileName().toString())) {

            throw new InvalidImportFileException(
                    "Checksum already associated with another case type"
            );
        }

        return switch (retentionImport.getStatus()) {

            case IMPORTING -> false;

            case IMPORTED -> {

                finalizeImport(
                        retentionImport.getId(),
                        workFile
                );

                yield true;
            }

            case DONE, DONE_WITH_ERRORS, REJECTED -> {

                log.warn(
                        "Duplicate file detected: {}",
                        workFile.getFileName()
                );

                moveFile(
                        workFile,
                        Path.of(rejectDirectory)
                );

                yield true;
            }
        };
    }

    private void finalizeImport(
            Long importId,
            Path workFile) throws IOException {

        Path doneFile = moveFile(
                workFile,
                Path.of(doneDirectory)
        );

        persistenceService.markDone(
                importId,
                doneFile.toString()
        );
    }

    private void rejectFile(
            RetentionImport retentionImport,
            Path workFile,
            Exception exception) {

        log.error(
                "Invalid import file: {}",
                workFile,
                exception
        );

        try {

            if (retentionImport != null
                    && retentionImport.getStatus() == ImportStatus.IMPORTING) {

                persistenceService.markRejected(
                        retentionImport.getId(),
                        exception.getMessage()
                );
            }

            moveFile(
                    workFile,
                    Path.of(rejectDirectory)
            );

        } catch (Exception moveException) {

            log.error(
                    "Unable to reject file: {}",
                    workFile,
                    moveException
            );
        }
    }

    private List<String> readReferences(Path file)
            throws IOException {

        List<String> references = Files.readAllLines(
                        file,
                        StandardCharsets.UTF_8
                )
                .stream()
                .map(String::strip)
                .filter(line -> !line.isBlank())
                .map(this::extractReference)
                .toList();

        if (references.isEmpty()) {

            throw new InvalidImportFileException(
                    "Empty CSV file"
            );
        }

        if (references.size() > 100) {

            throw new InvalidImportFileException(
                    "Maximum number of references exceeded: 100"
            );
        }

        return references;
    }

    private String extractReference(String line) {

        String reference = line
                .split("[;,]", -1)[0]
                .replace("\uFEFF", "")
                .strip();

        if (reference.isBlank()) {

            throw new InvalidImportFileException(
                    "Empty business reference"
            );
        }

        return reference;
    }

    private CaseType resolveCaseType(String fileName) {

        String normalized = fileName.toUpperCase(Locale.ROOT);

        if (normalized.startsWith("CS_CONTRACT_")) {
            return CaseType.CS_CONTRACT;
        }

        if (normalized.startsWith("PAYOUT_CONTRACT_")) {
            return CaseType.PAYOUT_CONTRACT;
        }

        throw new InvalidImportFileException(
                "Unsupported file name: " + fileName
        );
    }

    private String calculateChecksum(Path file)
            throws Exception {

        MessageDigest digest =
                MessageDigest.getInstance("SHA-256");

        try (InputStream input = Files.newInputStream(file)) {

            byte[] buffer = new byte[8192];

            int length;

            while ((length = input.read(buffer)) != -1) {

                digest.update(buffer, 0, length);
            }
        }

        return HexFormat.of().formatHex(digest.digest());
    }

    private List<Path> listFiles(Path directory)
            throws IOException {

        try (var files = Files.list(directory)) {

            return files
                    .filter(Files::isRegularFile)
                    .filter(file -> file.getFileName()
                            .toString()
                            .toLowerCase(Locale.ROOT)
                            .endsWith(".csv"))
                    .sorted()
                    .toList();
        }
    }

    private Path moveFile(
            Path source,
            Path destinationDirectory) throws IOException {

        Path destination = destinationDirectory.resolve(
                source.getFileName()
        );

        if (Files.exists(destination)) {

            throw new FileAlreadyExistsException(
                    destination.toString()
            );
        }

        return Files.move(source, destination);
    }

    private void initializeDirectories() throws IOException {

        Files.createDirectories(Path.of(inputDirectory));
        Files.createDirectories(Path.of(workDirectory));
        Files.createDirectories(Path.of(doneDirectory));
        Files.createDirectories(Path.of(rejectDirectory));
    }
}










package com.bnpp.leasing.batchcasepurge.service;

public class InvalidImportFileException
        extends RuntimeException {

    public InvalidImportFileException(String message) {
        super(message);
    }

    public InvalidImportFileException(
            String message,
            Throwable cause) {

        super(message, cause);
    }
}






package com.bnpp.leasing.batchcasepurge.batch.tasklet;

import com.bnpp.leasing.batchcasepurge.service.FileImportService;
import com.bnpp.leasing.batchcasepurge.service.ProcessingWindowService;

import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;

import org.springframework.batch.core.scope.context.ChunkContext;
import org.springframework.batch.core.step.StepContribution;
import org.springframework.batch.core.step.tasklet.Tasklet;
import org.springframework.batch.infrastructure.repeat.RepeatStatus;

@Slf4j
@RequiredArgsConstructor
public class FileImportTasklet implements Tasklet {

    private final FileImportService fileImportService;
    private final ProcessingWindowService windowService;

    @Override
    public RepeatStatus execute(
            StepContribution contribution,
            ChunkContext chunkContext) {

        if (!windowService.canTakeNewWork()) {

            log.info("File import processing window closed");

            return RepeatStatus.FINISHED;
        }

        fileImportService.importFiles();

        return RepeatStatus.FINISHED;
    }
}








package com.bnpp.leasing.batchcasepurge.repository;

import com.bnpp.leasing.batchcasepurge.domain.ImportStatus;
import com.bnpp.leasing.batchcasepurge.domain.RetentionImport;

import org.springframework.data.jpa.repository.JpaRepository;

import java.util.List;
import java.util.Optional;

public interface RetentionImportRepository
        extends JpaRepository<RetentionImport, Long> {

    Optional<RetentionImport> findByChecksum(
            String checksum
    );

    List<RetentionImport> findByStatus(
            ImportStatus status
    );

    boolean existsByStatus(
            ImportStatus status
    );
}


package com.bnpp.leasing.batchcasepurge.domain;

public enum ImportStatus {

    IMPORTING,
    IMPORTED,
    DONE,
    DONE_WITH_ERRORS,
    REJECTED
}








@Bean
FileImportTasklet fileImportTasklet(
        FileImportService fileImportService,
        ProcessingWindowService windowService) {

    return new FileImportTasklet(
            fileImportService,
            windowService
    );
}
