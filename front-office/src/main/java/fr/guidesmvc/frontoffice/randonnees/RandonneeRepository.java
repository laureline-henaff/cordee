package fr.guidesmvc.frontoffice.randonnees;

import java.sql.Date;
import java.util.List;
import java.util.Optional;

import org.springframework.data.jpa.repository.Modifying;
import org.springframework.data.jpa.repository.NativeQuery;
import org.springframework.data.repository.CrudRepository;
import org.springframework.data.repository.query.Param;
import org.springframework.transaction.annotation.Transactional;

public interface RandonneeRepository extends CrudRepository<RandonneeModel, Long> {
	
	@NativeQuery("""
			SELECT randonnees.*
			FROM randonnees
			WHERE randonnees.code_Guides = :guideId
			""")
	Iterable<RandonneeModel> findAllByGuideId(@Param("guideId") Long guideId);
	
	@NativeQuery("""
			SELECT randonnees.*
			FROM randonnees
			WHERE randonnees.code_Randonnees = :randonneeId
			AND randonnees.code_Guides = :guideId
			""")
	Optional<RandonneeModel> findByIdAndGuideId(@Param("randonneeId") Long randonneeId,
									  @Param("guideId") Long guideId);
	@Modifying
	@NativeQuery("""
			INSERT INTO randonnees (nbPersonnes_Randonnees, dateDebut_Randonnees, dateFin_Randonnees, code_Guides)
			VALUES (:nbPersonnes, :dateDebut, :dateFin, :guideId)
			""")
	void insertRandonnee(@Param("nbPersonnes") Integer nbPersonnes,
						 @Param("dateDebut") Date dateDebut,
						 @Param("dateFin") Date dateFin,
						 @Param("guideId") Long guideId);
	
	List<RandonneeModel> findAllRandonneeByGuideResponsableCodeGuides(Long guideId);
	
	@Transactional
	@Modifying
	@NativeQuery("""
			UPDATE randonnees
			SET dateFin_Randonnees = DATE_ADD(:dateReservation, INTERVAL 1 DAY)
			WHERE code_Randonnees = :randonneeId
			""")
	void updateDateFin(@Param("randonneeId") Long randonneeId,
					   @Param("dateReservation") Date dateReservation);
	
	@Transactional
	@Modifying
	@NativeQuery("""
			UPDATE randonnees
			SET randonnees.nbPersonnes_Randonnees = :nbPersonnes
			WHERE code_Randonnees = :randonneeId
			""")
	void updateNbPersonnes(@Param("randonneeId") Long randonneeId,
						   @Param("nbPersonnes") Integer nbPersonnes);
	
	@Transactional
	@Modifying
	@NativeQuery("""
			UPDATE randonnees
			SET dateFin_Randonnees = dateDebut_Randonnees
			WHERE code_Randonnees = :randonneeId
			""")
	void resetDateFin(@Param("randonneeId") Long randonneeId);
	
	@Transactional
	@Modifying
	@NativeQuery("""
			DELETE FROM randonnees
			WHERE code_Randonnees = :randonneeId
			""")
	void deleteRandonnee(@Param("randonneeId") Long randonneeId);
	
}
